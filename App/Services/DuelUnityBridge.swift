import Foundation
import SwiftUI
import UIKit

#if canImport(UnityFramework)
import UnityFramework
#endif

/// Launch payload serialized to Unity `SF4NativeBridge.LaunchMatchJson`.
struct DuelUnityLaunchPayload: Encodable, Sendable {
    let playerHero: Int
    let opponentHero: Int
    let stageTheme: Int
    let aiDifficulty: Int
    let tvCast60Mode: Bool
    let glbRootPath: String

    init(setup: DuelSetup, tvCast60Mode: Bool) {
        self.playerHero = Self.unityHeroIndex(setup.hero)
        self.opponentHero = Self.unityHeroIndex(setup.opponentHero)
        self.stageTheme = Self.unityStageIndex(setup.stageTheme)
        self.aiDifficulty = Self.unityDifficultyIndex(setup.difficulty)
        self.tvCast60Mode = tvCast60Mode
        self.glbRootPath = Bundle.main.resourceURL?.path ?? ""
    }

    private static func unityHeroIndex(_ hero: DuelGame.Hero) -> Int {
        switch hero {
        case .wuYong: return 0
        case .gale: return 1
        case .ember: return 2
        case .liu: return 3
        }
    }

    private static func unityStageIndex(_ theme: DuelStageTheme) -> Int {
        switch theme {
        case .sanctuary: return 0
        case .bambooShrine: return 1
        case .crimsonCliff: return 2
        case .frostBridge: return 3
        }
    }

    private static func unityDifficultyIndex(_ difficulty: DuelGame.Difficulty) -> Int {
        switch difficulty {
        case .learning: return 0
        case .challenging: return 1
        case .master: return 2
        }
    }
}

/// 60Hz input snapshot pushed from SwiftUI touch/gamepad controls into Unity `SF4NativeBridge.PushInputJson`.
struct DuelUnityInputPayload: Encodable, Sendable {
    let moveX: Int
    let vertical: Int
    let weapon: Bool
    let weaponHeld: Bool
    let heavy: Bool
    let kick: Bool
    let ranged: Bool
    let shadow: Bool
    let guardHeld: Bool
    let quickThrow: Bool

    init(
        moveX: Int,
        vertical: Int,
        weapon: Bool,
        weaponHeld: Bool = false,
        heavy: Bool,
        kick: Bool,
        ranged: Bool,
        shadow: Bool,
        guardHeld: Bool,
        quickThrow: Bool = false
    ) {
        self.moveX = moveX
        self.vertical = vertical
        self.weapon = weapon
        self.weaponHeld = weaponHeld
        self.heavy = heavy
        self.kick = kick
        self.ranged = ranged
        self.shadow = shadow
        self.guardHeld = guardHeld
        self.quickThrow = quickThrow
    }

    private enum CodingKeys: String, CodingKey {
        case moveX, vertical, weapon, weaponHeld, heavy, kick, ranged, shadow, quickThrow
        case guardHeld = "guard"
    }
}

/// Live HUD state posted back from Unity URP combat engine via C extern callback.
struct DuelUnityHudSnapshot: Decodable, Equatable, Sendable {
    let p1Hp: Int
    let p1MaxHp: Int
    let p1Energy: Int
    let p1Guard: Int
    let p1UltReady: Bool
    let p1RangedCd: Int
    let p1ShadowActive: Bool
    let p2Hp: Int
    let p2MaxHp: Int
    let p2Energy: Int
    let p2Guard: Int
    let p2ShadowActive: Bool
    let p1Wins: Int
    let p2Wins: Int
    let roundNumber: Int
    let roundTimeSeconds: Int
    let comboHits: Int
    let comboDamage: Int
    let maxCombo: Int
    let counterHits: Int
    let parryCount: Int
    let banner: String
    let matchOver: Bool
    let winnerIndex: Int
    let hitSeq: Int
    let hitDmg: Int
    let hitTarget: Int
    let hitKind: Int
    let hitScreenX: Double
    let hitScreenY: Double
    let p1ThrowMode: Int

    init(
        p1Hp: Int,
        p1MaxHp: Int,
        p1Energy: Int,
        p1Guard: Int,
        p1UltReady: Bool,
        p1RangedCd: Int = 0,
        p1ShadowActive: Bool = false,
        p2Hp: Int,
        p2MaxHp: Int,
        p2Energy: Int,
        p2Guard: Int,
        p2ShadowActive: Bool = false,
        p1Wins: Int,
        p2Wins: Int,
        roundNumber: Int = 1,
        roundTimeSeconds: Int = 99,
        comboHits: Int,
        comboDamage: Int = 0,
        maxCombo: Int = 0,
        counterHits: Int = 0,
        parryCount: Int = 0,
        banner: String,
        matchOver: Bool,
        winnerIndex: Int,
        hitSeq: Int = 0,
        hitDmg: Int = 0,
        hitTarget: Int = 1,
        hitKind: Int = 0,
        hitScreenX: Double = 0.5,
        hitScreenY: Double = 0.44,
        p1ThrowMode: Int = 0
    ) {
        self.p1Hp = p1Hp
        self.p1MaxHp = p1MaxHp
        self.p1Energy = p1Energy
        self.p1Guard = p1Guard
        self.p1UltReady = p1UltReady
        self.p1RangedCd = p1RangedCd
        self.p1ShadowActive = p1ShadowActive
        self.p2Hp = p2Hp
        self.p2MaxHp = p2MaxHp
        self.p2Energy = p2Energy
        self.p2Guard = p2Guard
        self.p2ShadowActive = p2ShadowActive
        self.p1Wins = p1Wins
        self.p2Wins = p2Wins
        self.roundNumber = roundNumber
        self.roundTimeSeconds = roundTimeSeconds
        self.comboHits = comboHits
        self.comboDamage = comboDamage
        self.maxCombo = maxCombo
        self.counterHits = counterHits
        self.parryCount = parryCount
        self.banner = banner
        self.matchOver = matchOver
        self.winnerIndex = winnerIndex
        self.hitSeq = hitSeq
        self.hitDmg = hitDmg
        self.hitTarget = hitTarget
        self.hitKind = hitKind
        self.hitScreenX = hitScreenX
        self.hitScreenY = hitScreenY
        self.p1ThrowMode = p1ThrowMode
    }

    private enum CodingKeys: String, CodingKey {
        case p1Hp, p1MaxHp, p1Energy, p1Guard, p1UltReady, p1RangedCd, p1ShadowActive
        case p2Hp, p2MaxHp, p2Energy, p2Guard, p2ShadowActive
        case p1Wins, p2Wins, roundNumber, roundTimeSeconds
        case comboHits, comboDamage, maxCombo, counterHits, parryCount
        case banner, matchOver, winnerIndex
        case hitSeq, hitDmg, hitTarget, hitKind, hitScreenX, hitScreenY, p1ThrowMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        p1Hp = try c.decode(Int.self, forKey: .p1Hp)
        p1MaxHp = try c.decode(Int.self, forKey: .p1MaxHp)
        p1Energy = try c.decode(Int.self, forKey: .p1Energy)
        p1Guard = try c.decode(Int.self, forKey: .p1Guard)
        p1UltReady = try c.decode(Bool.self, forKey: .p1UltReady)
        p1RangedCd = try c.decodeIfPresent(Int.self, forKey: .p1RangedCd) ?? 0
        p1ShadowActive = try c.decodeIfPresent(Bool.self, forKey: .p1ShadowActive) ?? false
        p2Hp = try c.decode(Int.self, forKey: .p2Hp)
        p2MaxHp = try c.decode(Int.self, forKey: .p2MaxHp)
        p2Energy = try c.decode(Int.self, forKey: .p2Energy)
        p2Guard = try c.decode(Int.self, forKey: .p2Guard)
        p2ShadowActive = try c.decodeIfPresent(Bool.self, forKey: .p2ShadowActive) ?? false
        p1Wins = try c.decode(Int.self, forKey: .p1Wins)
        p2Wins = try c.decode(Int.self, forKey: .p2Wins)
        roundNumber = try c.decodeIfPresent(Int.self, forKey: .roundNumber) ?? 1
        roundTimeSeconds = try c.decodeIfPresent(Int.self, forKey: .roundTimeSeconds) ?? 99
        comboHits = try c.decode(Int.self, forKey: .comboHits)
        comboDamage = try c.decodeIfPresent(Int.self, forKey: .comboDamage) ?? 0
        maxCombo = try c.decodeIfPresent(Int.self, forKey: .maxCombo) ?? 0
        counterHits = try c.decodeIfPresent(Int.self, forKey: .counterHits) ?? 0
        parryCount = try c.decodeIfPresent(Int.self, forKey: .parryCount) ?? 0
        banner = try c.decodeIfPresent(String.self, forKey: .banner) ?? ""
        matchOver = try c.decode(Bool.self, forKey: .matchOver)
        winnerIndex = try c.decode(Int.self, forKey: .winnerIndex)
        hitSeq = try c.decodeIfPresent(Int.self, forKey: .hitSeq) ?? 0
        hitDmg = try c.decodeIfPresent(Int.self, forKey: .hitDmg) ?? 0
        hitTarget = try c.decodeIfPresent(Int.self, forKey: .hitTarget) ?? 1
        hitKind = try c.decodeIfPresent(Int.self, forKey: .hitKind) ?? 0
        hitScreenX = try c.decodeIfPresent(Double.self, forKey: .hitScreenX) ?? 0.5
        hitScreenY = try c.decodeIfPresent(Double.self, forKey: .hitScreenY) ?? 0.44
        p1ThrowMode = try c.decodeIfPresent(Int.self, forKey: .p1ThrowMode) ?? 0
    }
}

/// Manages optional Unity-as-a-Library (`UnityFramework.xcframework`) runtime lifecycle.
/// When `UnityFramework` is not embedded (e.g. standard SceneKit CI builds), `isFrameworkAvailable`
/// returns `false` and the app seamlessly runs the native SceneKit engine with zero overhead.
@MainActor
final class DuelUnityRuntime: ObservableObject {
    static let shared = DuelUnityRuntime()

    private static weak var sharedInstanceRef: DuelUnityRuntime?
    private static weak var sharedUnityWindowRef: UIWindow?

    @Published private(set) var latestHud: DuelUnityHudSnapshot?
    @Published private(set) var lastMatchWinnerIndex: Int?
    @Published private(set) var isMatchPaused: Bool = false
    @Published var preferUnityRendererWhenBundled: Bool = true

    /// Lightweight callback for UIKit controls (`DuelWeaponControls`) so 20Hz HUD updates refresh
    /// Shadow/Ultimate/Ranged button gauges without triggering SwiftUI hierarchy relayouts.
    var onHudSnapshotUpdated: ((DuelUnityHudSnapshot) -> Void)?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var isSceneReady = false
    private(set) var isArenaMounted = false
    private var activeMountEpoch: Int = 0
    private var matchEpoch: Int = 0
    private var pendingLaunchPayload: DuelUnityLaunchPayload?
    private var coldBootRetryTask: Task<Void, Never>?

#if canImport(UnityFramework)
    private var ufw: UnityFramework?
    private var isBooted = false
#endif
    private weak var unityWindowRef: UIWindow?

    /// Non-eager static window check for `AppDelegate.supportedInterfaceOrientationsFor` so cold launch
    /// NEVER constructs `DuelUnityRuntime.shared` before the user actually enters a duel.
    static func isUnityWindowStatic(_ window: UIWindow?) -> Bool {
        guard let window else { return false }
        if let ref = sharedUnityWindowRef, window === ref { return true }
        if let rootVC = window.rootViewController {
            let className = NSStringFromClass(type(of: rootVC))
            if className.hasPrefix("Unity") { return true }
        }
        return false
    }

    static func handleMemoryWarningIfBooted() {
        sharedInstanceRef?.handleMemoryWarning()
    }

    /// Returns true if `window` is UnityFramework's internal hidden takeover window.
    func isUnityWindow(_ window: UIWindow?) -> Bool {
        guard let window else { return false }
        if let unityWindowRef, window === unityWindowRef { return true }
        return Self.isUnityWindowStatic(window)
    }

    private var observers: [NSObjectProtocol] = []

    private init() {
        Self.sharedInstanceRef = self
        let nc = NotificationCenter.default
        // Synchronous MainActor.assumeIsolated on queue: .main preserves strict FIFO event order
        // with zero per-snapshot Task allocations!
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnBridgeReady"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleBridgeReady()
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnHudSnapshot"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let json = note.userInfo?["json"] as? String
            MainActor.assumeIsolated {
                if let json {
                    self?.handleHudSnapshotJSON(json)
                }
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnHapticEvent"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let style = (note.userInfo?["style"] as? NSNumber)?.intValue ?? 0
            let intensity = (note.userInfo?["intensity"] as? NSNumber)?.floatValue ?? 0.7
            MainActor.assumeIsolated {
                self?.handleHapticEvent(style: style, intensity: intensity)
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnSoundEvent"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cueRaw = note.userInfo?["cue"] as? String
            let volume = (note.userInfo?["volume"] as? NSNumber)?.floatValue ?? 0.80
            let pan = (note.userInfo?["pan"] as? NSNumber)?.floatValue ?? 0.0
            MainActor.assumeIsolated {
                if let cueRaw {
                    self?.handleSoundEvent(cueRaw: cueRaw, volume: volume, pan: pan)
                }
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnMatchFinished"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let winner = (note.userInfo?["winnerIndex"] as? NSNumber)?.intValue ?? 0
            MainActor.assumeIsolated {
                self?.handleMatchFinished(winnerIndex: winner)
            }
        })
        // Guard against UnityFramework's internal `applicationDidBecomeActive:` secretly resuming its
        // 60fps Metal loop in the background after the player already returned to Shift/WuMind!
        observers.append(nc.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.isArenaMounted {
                    self.pauseUnity(true)
                }
            }
        })
    }

    /// True only when `UnityFramework.xcframework` was linked and embedded into this app bundle.
    var isFrameworkAvailable: Bool {
#if canImport(UnityFramework)
        return Self.unityFrameworkBundleURL != nil
#else
        return false
#endif
    }

    var shouldUseUnityRenderer: Bool {
        isFrameworkAvailable && preferUnityRendererWhenBundled
    }

    private static var unityFrameworkBundleURL: URL? {
        guard let frameworksURL = Bundle.main.privateFrameworksURL else { return nil }
        let candidate = frameworksURL.appendingPathComponent("UnityFramework.framework", isDirectory: true)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// Boots UnityFramework lazily, hides Unity's own takeover UIWindow so SwiftUI touch controls
    /// and HUD remain interactive on top, and returns Unity's live Metal rootView for embedding.
    func ensureRootView() -> UIView? {
#if canImport(UnityFramework)
        guard let frameworkURL = Self.unityFrameworkBundleURL,
              let bundle = Bundle(url: frameworkURL) else {
            return nil
        }
        let hostWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role != .windowExternalDisplayNonInteractive }
            .flatMap(\.windows)
            .first { $0.isKeyWindow && !isUnityWindow($0) }
            ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role != .windowExternalDisplayNonInteractive }
            .flatMap(\.windows)
            .first { !isUnityWindow($0) }

        if !bundle.isLoaded {
            bundle.load()
        }
        if ufw == nil,
           let principal = bundle.principalClass as? UnityFramework.Type {
            ufw = principal.getInstance()
        }
        guard let ufw else { return nil }
        if !isBooted {
            ufw.setDataBundleId("com.unity3d.framework")
            ufw.runEmbedded(withArgc: CommandLine.argc, argv: CommandLine.unsafeArgv, appLaunchOpts: nil)
            isBooted = true
        }
        if let unityWindow = ufw.appController()?.window {
            unityWindowRef = unityWindow
            Self.sharedUnityWindowRef = unityWindow
            unityWindow.isHidden = true
            unityWindow.isUserInteractionEnabled = false
            unityWindow.windowLevel = .normal - 1
        }
        hostWindow?.makeKeyAndVisible()
        return ufw.appController()?.rootView
#else
        return nil
#endif
    }

    func mountArena(into container: UIView, setup: DuelSetup, tvCast60Mode: Bool) -> Int {
        activeMountEpoch &+= 1
        let epoch = activeMountEpoch
        isArenaMounted = true
        updateIdleTimer()
        if let unityView = ensureRootView() {
            unityView.removeFromSuperview()
            unityView.frame = container.bounds
            unityView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            unityView.isUserInteractionEnabled = false
            container.addSubview(unityView)
            pauseUnity(false)
            launchMatch(setup: setup, tvCast60Mode: tvCast60Mode)
        }
        return epoch
    }

    func unmountArena(mountEpoch: Int, container: UIView) {
        // Ignore stale dismantle callbacks if a replacement arena has already mounted!
        guard mountEpoch == activeMountEpoch else { return }
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        pendingLaunchPayload = nil
        isArenaMounted = false
        isMatchPaused = false
        updateIdleTimer()

#if canImport(UnityFramework)
        // Re-home Unity's rootView cleanly back onto its hidden window so Unity's rootViewController
        // NEVER holds a detached view during portrait orientation transitions!
        if let unityView = ufw?.appController()?.rootView, unityView.superview === container {
            unityView.removeFromSuperview()
            if let unityWindow = unityWindowRef {
                unityView.frame = unityWindow.bounds
                if let rootVC = unityWindow.rootViewController, rootVC.view !== unityView {
                    rootVC.view.addSubview(unityView)
                } else {
                    unityWindow.addSubview(unityView)
                }
            }
        }
#endif
        stopMatchAudio()
        pauseUnity(true)
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isArenaMounted && !isMatchPaused
    }

    func launchMatch(setup: DuelSetup, tvCast60Mode: Bool) {
        let payload = DuelUnityLaunchPayload(setup: setup, tvCast60Mode: tvCast60Mode)
        matchEpoch &+= 1
        let epoch = matchEpoch
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        pendingLaunchPayload = payload
        latestHud = nil
        lastMatchWinnerIndex = nil
        isMatchPaused = false
        updateIdleTimer()

        // Activate native 37-cue Foley synthesizer + stage-themed adaptive Eastern martial BGM.
        DuelOriginalSound.shared.setStageTheme(setup.stageTheme)
        DuelOriginalSound.shared.setActive(true)
        DuelAdaptiveBGM.shared.setStageTheme(setup.stageTheme)
        DuelAdaptiveBGM.shared.setMode(.battle, paused: false)
        DuelAdaptiveBGM.shared.updateCombatMood(shadowBlend: 0, intense: 0)
        DuelHapticsEngine.shared.prepare()

        if isSceneReady {
            sendLaunchPayload(payload)
        } else {
            // Cold-boot resilience: retry dispatch if OnBridgeReady hasn't arrived yet, keeping payload
            // intact until OnBridgeReady or the first OnHudSnapshot proves Unity received it!
            coldBootRetryTask = Task { @MainActor [weak self] in
                for delayMs in [700, 900] {
                    try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
                    guard let self, !Task.isCancelled, self.isArenaMounted, self.matchEpoch == epoch else { return }
                    if let pending = self.pendingLaunchPayload {
                        self.sendLaunchPayload(pending)
                    } else {
                        return
                    }
                }
            }
        }
    }

    private func sendLaunchPayload(_ payload: DuelUnityLaunchPayload) {
        guard let json = encodeJSON(payload) else { return }
        sendMessage(object: "SF4NativeBridge", method: "LaunchMatchJson", message: json)
    }

    func pushInput(_ input: DuelUnityInputPayload) {
        guard isArenaMounted, !isMatchPaused else { return }
        guard let json = encodeJSON(input) else { return }
        sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: json)
    }

    func setMatchPaused(_ paused: Bool) {
        guard isArenaMounted else { return }
        if paused {
            // Flush a neutral input packet BEFORE pausing so lifted thumbs never stick on resume!
            let neutral = DuelUnityInputPayload(
                moveX: 0, vertical: 0, weapon: false, weaponHeld: false,
                heavy: false, kick: false, ranged: false, shadow: false, guardHeld: false
            )
            if let json = encodeJSON(neutral) {
                sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: json)
            }
        }
        isMatchPaused = paused
        updateIdleTimer()
        DuelOriginalSound.shared.setActive(!paused)
        DuelAdaptiveBGM.shared.setMode(.battle, paused: paused)
        sendMessage(object: "SF4NativeBridge", method: "SetPaused", message: paused ? "1" : "0")
    }

    func togglePause() {
        setMatchPaused(!isMatchPaused)
    }

    func handleSystemInterruption() {
        guard isArenaMounted, !isMatchPaused else { return }
        let over = (latestHud?.matchOver ?? false) || (lastMatchWinnerIndex != nil)
        guard !over else { return }
        setMatchPaused(true)
    }

    func requestRematch() {
        guard isArenaMounted else { return }
        matchEpoch &+= 1
        latestHud = nil
        lastMatchWinnerIndex = nil
        isMatchPaused = false
        updateIdleTimer()
        DuelOriginalSound.shared.setActive(true)
        DuelAdaptiveBGM.shared.setMode(.battle, paused: false)
        DuelAdaptiveBGM.shared.updateCombatMood(shadowBlend: 0, intense: 0)
        sendMessage(object: "SF4NativeBridge", method: "RequestRematch", message: "")
    }

    func stopMatchAudio() {
        isMatchPaused = false
        DuelOriginalSound.shared.setActive(false)
        // Never kill Lobby BGM if the Lobby already took over audio before dismantleUIView ran!
        if DuelAdaptiveBGM.shared.currentMode != .lobby {
            DuelAdaptiveBGM.shared.setMode(.stopped)
        }
    }

    func handleMemoryWarning() {
#if canImport(UnityFramework)
        guard isBooted else { return }
        sendMessage(object: "SF4NativeBridge", method: "HandleMemoryWarning", message: "")
#endif
    }

    func pauseUnity(_ paused: Bool) {
#if canImport(UnityFramework)
        if isBooted {
            ufw?.pause(paused)
        }
#else
        _ = paused
#endif
    }

    private func sendMessage(object: String, method: String, message: String) {
#if canImport(UnityFramework)
        guard isBooted, let ufw else { return }
        ufw.sendMessageToGO(withName: object, functionName: method, message: message)
#else
        _ = (object, method, message)
#endif
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Callbacks from Unity C# `[DllImport("__Internal")]`

    fileprivate func handleBridgeReady() {
        isSceneReady = true
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        if let payload = pendingLaunchPayload {
            pendingLaunchPayload = nil
            sendLaunchPayload(payload)
        }
    }

    fileprivate func handleHudSnapshotJSON(_ json: String) {
        guard isArenaMounted else { return }
        guard let data = json.data(using: .utf8) else { return }
        let snapshot: DuelUnityHudSnapshot
        do {
            snapshot = try decoder.decode(DuelUnityHudSnapshot.self, from: data)
        } catch {
            NSLog("[DuelUnityBridge] Failed to decode HudSnapshot JSON: %@", String(describing: error))
            return
        }
        isSceneReady = true
        pendingLaunchPayload = nil
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        if latestHud != snapshot {
            latestHud = snapshot
        }

        let shadowActive = snapshot.p1ShadowActive || snapshot.p2ShadowActive
        let p1Low = Double(snapshot.p1Hp) / Double(max(1, snapshot.p1MaxHp)) < 0.30
        let p2Low = Double(snapshot.p2Hp) / Double(max(1, snapshot.p2MaxHp)) < 0.30
        let intense = snapshot.p1Wins >= 1 || snapshot.p2Wins >= 1 || p1Low || p2Low
        DuelAdaptiveBGM.shared.updateCombatMood(
            shadowBlend: shadowActive ? 1.0 : 0.0,
            intense: intense ? 1.0 : 0.0
        )
        onHudSnapshotUpdated?(snapshot)
    }

    fileprivate func handleHapticEvent(style: Int, intensity: Float) {
        guard isArenaMounted else { return }
        let pattern: DuelHapticsEngine.Pattern
        if style >= 2 {
            pattern = .koFinishSlam
        } else if style == 1 {
            pattern = .heavyImpact
        } else {
            pattern = .lightTap
        }
        DuelHapticsEngine.shared.play(pattern, intensity: intensity)
    }

    fileprivate func handleSoundEvent(cueRaw: String, volume: Float, pan: Float) {
        guard isArenaMounted else { return }
        guard let cue = DuelOriginalAudioPCM.Cue(rawValue: cueRaw) else { return }
        DuelOriginalSound.shared.play(cue, volume: volume, pan: pan)
        switch cue {
        case .koFinishBoom:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 1.4)
        case .phase2SlowMoBoom:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 1.2)
        case .shunGokuSlash, .emperorVoidRoar:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 0.85)
        case .roundGong:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 0.65)
        default:
            break
        }
    }

    fileprivate func handleMatchFinished(winnerIndex: Int) {
        guard isArenaMounted else { return }
        lastMatchWinnerIndex = winnerIndex
        if isMatchPaused {
            isMatchPaused = false
            updateIdleTimer()
        }
    }
}

/// SwiftUI view embedding Unity's Metal `rootView` cleanly beneath SwiftUI controls and HUD.
struct DuelUnityArenaHostView: UIViewRepresentable {
    let setup: DuelSetup
    let tvCast60Mode: Bool

    final class Coordinator {
        var mountEpoch: Int = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: UIScreen.main.bounds)
        container.backgroundColor = .black
        container.isUserInteractionEnabled = false
        context.coordinator.mountEpoch = DuelUnityRuntime.shared.mountArena(
            into: container,
            setup: setup,
            tvCast60Mode: tvCast60Mode
        )
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        for sub in uiView.subviews where sub.frame != uiView.bounds {
            sub.frame = uiView.bounds
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        DuelUnityRuntime.shared.unmountArena(mountEpoch: coordinator.mountEpoch, container: uiView)
    }
}

private struct UnityFloatingDamageItem: Identifiable, Equatable {
    let id: Int
    let text: String
    let kind: Int
    let normX: Double
    let normY: Double
}

private struct UnityFloatingDamageView: View {
    let item: UnityFloatingDamageItem
    @State private var popped = false
    @State private var faded = false

    private var color: Color {
        switch item.kind {
        case 1: return Color(red: 1.0, green: 0.72, blue: 0.20) // Crit / Counter gold-orange
        case 2: return Color(red: 1.0, green: 0.88, blue: 0.42) // Headshot amber-gold
        case 3: return Color(red: 0.36, green: 0.94, blue: 1.0)  // Shadow / Ultimate ice-cyan
        case 4: return Color(red: 1.0, green: 0.30, blue: 0.22) // Guard break crimson
        case 5: return Color(red: 0.34, green: 0.96, blue: 0.56) // Lifesteal emerald
        default: return Color(red: 0.98, green: 0.96, blue: 0.92) // Normal ivory
        }
    }

    private var fontSize: CGFloat {
        switch item.kind {
        case 1, 3, 4: return 22
        case 2: return 19
        default: return 17
        }
    }

    var body: some View {
        Text(item.text)
            .font(.system(size: fontSize, weight: .black, design: .rounded))
            .foregroundStyle(color)
            .shadow(color: .black.opacity(0.92), radius: 2, x: 0, y: 1.5)
            .shadow(color: color.opacity(0.55), radius: 8, x: 0, y: 0)
            .scaleEffect(popped ? 1.0 : 1.42)
            .offset(y: faded ? -48 : (popped ? -14 : 0))
            .opacity(faded ? 0 : 1)
            .onAppear {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.58)) {
                    popped = true
                }
                withAnimation(.easeOut(duration: 0.54).delay(0.18)) {
                    faded = true
                }
            }
            .allowsHitTesting(false)
    }
}

/// Live SwiftUI HUD mirror driven by Unity `SF4CombatEngine` snapshots when Unity URP is active.
/// Features SF4 delayed gold damage drain bars, guard integrity gauges, pulsing Shadow Energy,
/// real-time floating damage popups, combo damage tracker, dynamic combat callout banners, and post-match telemetry summary.
struct DuelUnityHudOverlay: View {
    let session: DuelSession
    let setup: DuelSetup
    let onExit: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var unity = DuelUnityRuntime.shared
    @State private var p1DrainRatio: Double = 1.0
    @State private var p2DrainRatio: Double = 1.0
    @State private var damagePopups: [UnityFloatingDamageItem] = []
    @State private var lastSeenHitSeq: Int = 0
    @State private var popupGeneration: Int = 0

    private var snap: DuelUnityHudSnapshot {
        unity.latestHud ?? DuelUnityHudSnapshot(
            p1Hp: 5400, p1MaxHp: 5400, p1Energy: 0, p1Guard: 1000, p1UltReady: false,
            p2Hp: 5400, p2MaxHp: 5400, p2Energy: 0, p2Guard: 1000,
            p1Wins: 0, p2Wins: 0, roundNumber: 1, roundTimeSeconds: 99,
            comboHits: 0, banner: "", matchOver: false, winnerIndex: -1
        )
    }

    private var p1HpRatio: Double {
        min(1.0, max(0.0, Double(snap.p1Hp) / Double(max(1, snap.p1MaxHp))))
    }

    private var p2HpRatio: Double {
        min(1.0, max(0.0, Double(snap.p2Hp) / Double(max(1, snap.p2MaxHp))))
    }

    private var isMatchOver: Bool {
        snap.matchOver || unity.lastMatchWinnerIndex != nil
    }

    private var isPauseModalVisible: Bool {
        unity.isMatchPaused && !isMatchOver
    }

    private var resolvedWinnerIndex: Int {
        snap.matchOver ? snap.winnerIndex : (unity.lastMatchWinnerIndex ?? snap.winnerIndex)
    }

    var body: some View {
        ZStack {
            // Full-screen normalized viewport coordinate space matching Unity's camera projection 1:1
            // even on Dynamic Island / notch landscape safe-area insets!
            GeometryReader { geo in
                ForEach(damagePopups) { item in
                    UnityFloatingDamageView(item: item)
                        .position(
                            x: geo.size.width * item.normX,
                            y: geo.size.height * item.normY
                        )
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 8) {
                topHudBar
                if !snap.banner.isEmpty {
                    calloutBanner(snap.banner)
                }
                if snap.comboHits >= 2 {
                    comboCounter
                }
                Spacer()
            }

            if isPauseModalVisible || isMatchOver {
                Color.black.opacity(0.46)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                overlayModalCard
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active && !isMatchOver {
                session.clearInput()
                unity.setMatchPaused(true)
            }
        }
        .onDisappear {
            session.shutdown()
        }
        .onChange(of: snap.hitSeq) { newSeq in
            if newSeq < lastSeenHitSeq {
                lastSeenHitSeq = newSeq
                return
            }
            guard newSeq > lastSeenHitSeq else { return }
            lastSeenHitSeq = newSeq
            let label: String
            switch snap.hitKind {
            case 1: label = "暴击 \(snap.hitDmg)!"
            case 2: label = "头部 \(snap.hitDmg)"
            case 3: label = "暗影 \(snap.hitDmg)"
            case 4: label = "破防!"
            case 5: label = "+\(snap.hitDmg)"
            default: label = "\(snap.hitDmg)"
            }
            let jitterX = Double((newSeq % 5) - 2) * 0.018
            let jitterY = Double((newSeq % 3) - 1) * 0.022
            let item = UnityFloatingDamageItem(
                id: newSeq,
                text: label,
                kind: snap.hitKind,
                normX: min(0.88, max(0.12, snap.hitScreenX + jitterX)),
                normY: min(0.76, max(0.20, snap.hitScreenY + jitterY))
            )
            damagePopups.append(item)
            if damagePopups.count > 10 {
                damagePopups.removeFirst(damagePopups.count - 10)
            }
            let seqToRemove = newSeq
            let gen = popupGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) {
                guard popupGeneration == gen else { return }
                damagePopups.removeAll { $0.id == seqToRemove }
            }
        }
        .onChange(of: snap.p1Hp) { _ in
            let nextRatio = p1HpRatio
            if nextRatio > p1DrainRatio {
                p1DrainRatio = nextRatio
            } else {
                withAnimation(.easeOut(duration: 0.55).delay(0.18)) {
                    p1DrainRatio = nextRatio
                }
            }
        }
        .onChange(of: snap.p2Hp) { _ in
            let nextRatio = p2HpRatio
            if nextRatio > p2DrainRatio {
                p2DrainRatio = nextRatio
            } else {
                withAnimation(.easeOut(duration: 0.55).delay(0.18)) {
                    p2DrainRatio = nextRatio
                }
            }
        }
        .onChange(of: snap.roundNumber) { _ in
            p1DrainRatio = p1HpRatio
            p2DrainRatio = p2HpRatio
            popupGeneration &+= 1
            damagePopups.removeAll()
        }
    }

    private var topHudBar: some View {
        HStack(alignment: .top, spacing: 12) {
            fighterGauge(
                name: setup.hero.name,
                hpRatio: p1HpRatio,
                drainRatio: p1DrainRatio,
                guardMeter: snap.p1Guard,
                energy: snap.p1Energy,
                wins: snap.p1Wins,
                ultReady: snap.p1UltReady,
                shadowActive: snap.p1ShadowActive,
                trailing: false
            )
            VStack(spacing: 2) {
                Button {
                    guard !isMatchOver else { return }
                    let willPause = !unity.isMatchPaused
                    session.clearInput()
                    if !willPause {
                        session.resume()
                    }
                    unity.setMatchPaused(willPause)
                } label: {
                    Image(systemName: unity.isMatchPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.68), in: Circle())
                        .overlay(Circle().stroke(Color(red: 0.94, green: 0.78, blue: 0.42).opacity(0.42), lineWidth: 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isMatchOver)
                .opacity(isMatchOver ? 0.35 : 1.0)
                .accessibilityLabel("暂停或继续对决")
                .accessibilityIdentifier("duel.unity.pause")

                HStack(spacing: 4) {
                    Text("R\(max(1, snap.roundNumber))")
                        .font(.system(size: 10, weight: .black, design: .rounded))
                        .foregroundStyle(Color(red: 0.96, green: 0.84, blue: 0.52))
                    Text("\(max(0, min(99, snap.roundTimeSeconds)))")
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundStyle(snap.roundTimeSeconds <= 15 ? Color(red: 1.0, green: 0.36, blue: 0.28) : .white)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.black.opacity(0.66), in: Capsule())
                .allowsHitTesting(false)
            }
            fighterGauge(
                name: setup.opponentHero.name,
                hpRatio: p2HpRatio,
                drainRatio: p2DrainRatio,
                guardMeter: snap.p2Guard,
                energy: snap.p2Energy,
                wins: snap.p2Wins,
                ultReady: snap.p2Energy >= 100,
                shadowActive: snap.p2ShadowActive,
                trailing: true
            )
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private func calloutBanner(_ text: String) -> some View {
        let accent = bannerAccentColor(for: text)
        return Text(text)
            .font(.system(size: 17, weight: .black))
            .tracking(1.2)
            .foregroundStyle(accent)
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(.black.opacity(0.76), in: Capsule())
            .overlay(Capsule().stroke(accent.opacity(0.75), lineWidth: 1.2))
            .shadow(color: accent.opacity(0.45), radius: 10, x: 0, y: 0)
            .allowsHitTesting(false)
    }

    private func bannerAccentColor(for text: String) -> Color {
        if text.contains("奥义") || text.contains("瞬狱") || text.contains("裁决") || text.contains("擎天") || text.contains("虚空") {
            return Color(red: 0.40, green: 0.94, blue: 1.0)
        }
        if text.contains("弹反") || text.contains("拼刀") || text.contains("拆投") {
            return Color(red: 0.62, green: 0.96, blue: 1.0)
        }
        if text.contains("破招") || text.contains("破防") || text.contains("撞墙") {
            return Color(red: 1.0, green: 0.44, blue: 0.24)
        }
        if text.contains("暗影化身") || text.contains("暗影兽") {
            return Color(red: 0.80, green: 0.46, blue: 1.0)
        }
        return Color(red: 0.98, green: 0.86, blue: 0.48)
    }

    private var comboCounter: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(snap.comboHits) 连击")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 0.46, green: 0.96, blue: 1.0), Color(red: 0.98, green: 0.86, blue: 0.42)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                if snap.comboDamage > 0 {
                    Text("\(snap.comboDamage) 伤害")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(red: 0.40, green: 0.92, blue: 1.0).opacity(0.55), lineWidth: 1)
            )
            Spacer()
        }
        .padding(.horizontal, 22)
        .allowsHitTesting(false)
    }

    private var overlayModalCard: some View {
        VStack(spacing: 14) {
            Text(isMatchOver ? (resolvedWinnerIndex == 0 ? "胜 利" : "战 败") : "对决已暂停")
                .font(.system(size: 26, weight: .black))
                .foregroundStyle(
                    isMatchOver && resolvedWinnerIndex != 0
                        ? Color(red: 0.96, green: 0.42, blue: 0.36)
                        : Color(red: 0.96, green: 0.82, blue: 0.44)
                )
            Text("Unity URP 暗影引擎 · 局分 \(snap.p1Wins) : \(snap.p2Wins)")
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.76))

            if isMatchOver {
                HStack(spacing: 14) {
                    telemetryPill(title: "最大连击", value: "\(snap.maxCombo)")
                    telemetryPill(title: "破招", value: "\(snap.counterHits)")
                    telemetryPill(title: "精准弹反", value: "\(snap.parryCount)")
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 12) {
                if !isMatchOver {
                    Button {
                        session.resume()
                        unity.setMatchPaused(false)
                    } label: {
                        Text("继续战斗").lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("继续战斗")
                    .accessibilityIdentifier("duel.unity.resume")
                }
                Button {
                    p1DrainRatio = 1.0
                    p2DrainRatio = 1.0
                    popupGeneration &+= 1
                    lastSeenHitSeq = 0
                    damagePopups.removeAll()
                    session.resume()
                    unity.requestRematch()
                } label: {
                    Text("再来一局").lineLimit(1).minimumScaleFactor(0.75)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("再来一局")
                .accessibilityIdentifier("duel.unity.rematch")
                Button {
                    session.clearInput()
                    unity.stopMatchAudio()
                    unity.pauseUnity(true)
                    if let onExit { onExit() } else { dismiss() }
                } label: {
                    Text("返回大厅").lineLimit(1).minimumScaleFactor(0.75)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityLabel("返回大厅")
                .accessibilityIdentifier("duel.unity.exit")
            }
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(red: 0.88, green: 0.72, blue: 0.38).opacity(0.55), lineWidth: 1)
        )
    }

    private func telemetryPill(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .black, design: .rounded))
                .foregroundStyle(Color(red: 0.44, green: 0.94, blue: 1.0))
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.72))
        }
        .frame(minWidth: 64)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func fighterGauge(
        name: String,
        hpRatio: Double,
        drainRatio: Double,
        guardMeter: Int,
        energy: Int,
        wins: Int,
        ultReady: Bool,
        shadowActive: Bool,
        trailing: Bool
    ) -> some View {
        let energyRatio = min(1.0, max(0.0, Double(energy) / 100.0))
        let guardRatio = min(1.0, max(0.0, Double(guardMeter) / 1000.0))
        let guardDanger = guardMeter < 260
        let align: Alignment = trailing ? .trailing : .leading
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 3) {
            HStack(spacing: 6) {
                if trailing {
                    statusChip(ultReady: ultReady, shadowActive: shadowActive)
                    roundDots(wins: wins)
                }
                Text(name)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !trailing {
                    roundDots(wins: wins)
                    statusChip(ultReady: ultReady, shadowActive: shadowActive)
                }
            }

            // SF4 Health Bar + Delayed Gold Drain Layer
            GeometryReader { geo in
                ZStack(alignment: align) {
                    Capsule().fill(.black.opacity(0.68))
                    Capsule()
                        .fill(Color(red: 1.0, green: 0.84, blue: 0.34).opacity(0.92))
                        .frame(width: geo.size.width * max(hpRatio, drainRatio))
                    Capsule()
                        .fill(LinearGradient(
                            colors: hpRatio < 0.28
                                ? [Color(red: 0.96, green: 0.16, blue: 0.18), Color(red: 1.0, green: 0.42, blue: 0.18)]
                                : [Color(red: 0.86, green: 0.20, blue: 0.20), Color(red: 0.98, green: 0.64, blue: 0.22)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: geo.size.width * hpRatio)
                }
                .overlay(Capsule().stroke(.white.opacity(0.32), lineWidth: 1))
            }
            .frame(height: 12)

            // Guard Integrity Meter (silver-gold -> warning crimson when near Guard Break)
            GeometryReader { geo in
                ZStack(alignment: align) {
                    Capsule().fill(.black.opacity(0.48))
                    Capsule()
                        .fill(guardDanger ? Color(red: 1.0, green: 0.28, blue: 0.24) : Color(red: 0.88, green: 0.84, blue: 0.72))
                        .frame(width: geo.size.width * guardRatio)
                }
            }
            .frame(height: 3.5)

            // Shadow Energy Bar (blue -> electric ice-cyan / gold glow at 100%)
            GeometryReader { geo in
                ZStack(alignment: align) {
                    Capsule().fill(.black.opacity(0.58))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: (ultReady || shadowActive)
                                    ? [Color(red: 0.24, green: 0.88, blue: 1.0), Color(red: 0.92, green: 0.98, blue: 1.0)]
                                    : [Color(red: 0.16, green: 0.50, blue: 0.92), Color(red: 0.32, green: 0.80, blue: 1.0)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * energyRatio)
                }
                .overlay(
                    Capsule().stroke(
                        (ultReady || shadowActive) ? Color(red: 0.44, green: 0.95, blue: 1.0).opacity(0.85) : .clear,
                        lineWidth: 0.8
                    )
                )
            }
            .frame(height: 6)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func statusChip(ultReady: Bool, shadowActive: Bool) -> some View {
        if shadowActive {
            Text("暗影态")
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(Color(red: 0.44, green: 0.96, blue: 1.0))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(red: 0.08, green: 0.26, blue: 0.36).opacity(0.85), in: Capsule())
        } else if ultReady {
            Text("奥义满")
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(Color(red: 1.0, green: 0.88, blue: 0.36))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(red: 0.32, green: 0.22, blue: 0.06).opacity(0.88), in: Capsule())
        }
    }

    private func roundDots(wins: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { idx in
                Circle()
                    .fill(idx < wins ? Color(red: 0.98, green: 0.82, blue: 0.36) : Color.white.opacity(0.22))
                    .frame(width: 7, height: 7)
            }
        }
    }
}
