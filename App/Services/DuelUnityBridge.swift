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
    let heavy: Bool
    let kick: Bool
    let ranged: Bool
    let shadow: Bool
    let guardHeld: Bool

    private enum CodingKeys: String, CodingKey {
        case moveX, vertical, weapon, heavy, kick, ranged, shadow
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
    let p2Hp: Int
    let p2MaxHp: Int
    let p2Energy: Int
    let p2Guard: Int
    let p1Wins: Int
    let p2Wins: Int
    let comboHits: Int
    let banner: String
    let matchOver: Bool
    let winnerIndex: Int
}

/// Manages optional Unity-as-a-Library (`UnityFramework.xcframework`) runtime lifecycle.
/// When `UnityFramework` is not embedded (e.g. standard SceneKit CI builds), `isFrameworkAvailable`
/// returns `false` and the app seamlessly runs the native SceneKit engine with zero overhead.
@MainActor
final class DuelUnityRuntime: ObservableObject {
    static let shared = DuelUnityRuntime()

    @Published private(set) var latestHud: DuelUnityHudSnapshot?
    @Published private(set) var lastMatchWinnerIndex: Int?
    @Published var preferUnityRendererWhenBundled: Bool = true

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var isSceneReady = false
    private var pendingLaunchPayload: DuelUnityLaunchPayload?

#if canImport(UnityFramework)
    private var ufw: UnityFramework?
    private var isBooted = false
#endif

    private var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnBridgeReady"),
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                DuelUnityRuntime.shared.handleBridgeReady()
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnHudSnapshot"),
            object: nil,
            queue: .main
        ) { note in
            let json = note.userInfo?["json"] as? String
            Task { @MainActor in
                if let json {
                    DuelUnityRuntime.shared.handleHudSnapshotJSON(json)
                }
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnHapticEvent"),
            object: nil,
            queue: .main
        ) { note in
            let style = (note.userInfo?["style"] as? NSNumber)?.intValue ?? 0
            let intensity = (note.userInfo?["intensity"] as? NSNumber)?.floatValue ?? 0.7
            Task { @MainActor in
                DuelUnityRuntime.shared.handleHapticEvent(style: style, intensity: intensity)
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnMatchFinished"),
            object: nil,
            queue: .main
        ) { note in
            let winner = (note.userInfo?["winnerIndex"] as? NSNumber)?.intValue ?? 0
            Task { @MainActor in
                DuelUnityRuntime.shared.handleMatchFinished(winnerIndex: winner)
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
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)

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
            unityWindow.isHidden = true
            unityWindow.isUserInteractionEnabled = false
        }
        hostWindow?.makeKeyAndVisible()
        return ufw.appController()?.rootView
#else
        return nil
#endif
    }

    func launchMatch(setup: DuelSetup, tvCast60Mode: Bool) {
        let payload = DuelUnityLaunchPayload(setup: setup, tvCast60Mode: tvCast60Mode)
        pendingLaunchPayload = payload
        latestHud = nil
        lastMatchWinnerIndex = nil
        if isSceneReady {
            flushPendingLaunch()
        } else {
            // Fallback retry in case Unity completed Start() before Swift subscribed
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                if self.pendingLaunchPayload != nil {
                    self.flushPendingLaunch()
                }
            }
        }
    }

    private func flushPendingLaunch() {
        guard let payload = pendingLaunchPayload,
              let json = encodeJSON(payload) else { return }
        sendMessage(object: "SF4NativeBridge", method: "LaunchMatchJson", message: json)
        if isSceneReady {
            pendingLaunchPayload = nil
        }
    }

    func pushInput(_ input: DuelUnityInputPayload) {
        guard let json = encodeJSON(input) else { return }
        sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: json)
    }

    func togglePause() {
        sendMessage(object: "SF4NativeBridge", method: "TogglePause", message: "")
    }

    func requestRematch() {
        lastMatchWinnerIndex = nil
        sendMessage(object: "SF4NativeBridge", method: "RequestRematch", message: "")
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
        flushPendingLaunch()
    }

    fileprivate func handleHudSnapshotJSON(_ json: String) {
        guard let data = json.data(using: .utf8),
              let snapshot = try? decoder.decode(DuelUnityHudSnapshot.self, from: data) else {
            return
        }
        isSceneReady = true
        pendingLaunchPayload = nil
        latestHud = snapshot
    }

    fileprivate func handleHapticEvent(style: Int, intensity: Float) {
        guard DuelControlPreferences.shared.hapticsEnabled else { return }
        let feedbackStyle: UIImpactFeedbackGenerator.FeedbackStyle = style >= 1 ? .heavy : .medium
        let generator = UIImpactFeedbackGenerator(style: feedbackStyle)
        generator.impactOccurred(intensity: CGFloat(min(1.0, max(0.2, intensity))))
    }

    fileprivate func handleMatchFinished(winnerIndex: Int) {
        lastMatchWinnerIndex = winnerIndex
    }
}

/// SwiftUI view embedding Unity's Metal `rootView` cleanly beneath SwiftUI controls and HUD.
struct DuelUnityArenaHostView: UIViewRepresentable {
    let setup: DuelSetup
    let tvCast60Mode: Bool

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: UIScreen.main.bounds)
        container.backgroundColor = .black
        container.isUserInteractionEnabled = false

        if let unityView = DuelUnityRuntime.shared.ensureRootView() {
            unityView.removeFromSuperview()
            unityView.frame = container.bounds
            unityView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            unityView.isUserInteractionEnabled = false
            container.addSubview(unityView)
            DuelUnityRuntime.shared.pauseUnity(false)
            DuelUnityRuntime.shared.launchMatch(setup: setup, tvCast60Mode: tvCast60Mode)
        }
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        for sub in uiView.subviews where sub.frame != uiView.bounds {
            sub.frame = uiView.bounds
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        DuelUnityRuntime.shared.pauseUnity(true)
    }
}

/// Live SwiftUI HUD mirror driven by Unity `SF4CombatEngine` snapshots when Unity URP is active.
struct DuelUnityHudOverlay: View {
    let setup: DuelSetup
    let onExit: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var unity = DuelUnityRuntime.shared
    @State private var pauseOpen = false

    private var snap: DuelUnityHudSnapshot {
        unity.latestHud ?? DuelUnityHudSnapshot(
            p1Hp: 5400, p1MaxHp: 5400, p1Energy: 0, p1Guard: 1000, p1UltReady: false,
            p2Hp: 5400, p2MaxHp: 5400, p2Energy: 0, p2Guard: 1000,
            p1Wins: 0, p2Wins: 0, comboHits: 0, banner: "", matchOver: false, winnerIndex: -1
        )
    }

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 14) {
                    fighterGauge(
                        name: setup.hero.name,
                        hp: snap.p1Hp,
                        maxHp: max(1, snap.p1MaxHp),
                        energy: snap.p1Energy,
                        wins: snap.p1Wins,
                        ultReady: snap.p1UltReady,
                        trailing: false
                    )
                    Button {
                        pauseOpen.toggle()
                        unity.togglePause()
                    } label: {
                        Image(systemName: pauseOpen ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.black.opacity(0.65), in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.28), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("暂停或继续对决")
                    .accessibilityIdentifier("duel.unity.pause")
                    fighterGauge(
                        name: setup.opponentHero.name,
                        hp: snap.p2Hp,
                        maxHp: max(1, snap.p2MaxHp),
                        energy: snap.p2Energy,
                        wins: snap.p2Wins,
                        ultReady: snap.p2Energy >= 100,
                        trailing: true
                    )
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)

                if !snap.banner.isEmpty {
                    Text(snap.banner)
                        .font(.system(size: 16, weight: .black))
                        .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.48))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().stroke(Color(red: 0.95, green: 0.78, blue: 0.36).opacity(0.7), lineWidth: 1))
                        .allowsHitTesting(false)
                }

                if snap.comboHits >= 2 {
                    HStack {
                        Text("\(snap.comboHits) 连击")
                            .font(.system(size: 20, weight: .black, design: .rounded))
                            .foregroundStyle(Color(red: 0.40, green: 0.92, blue: 1.0))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.60), in: Capsule())
                        Spacer()
                    }
                    .padding(.horizontal, 22)
                    .allowsHitTesting(false)
                }

                Spacer()
            }

            if pauseOpen || snap.matchOver {
                VStack(spacing: 14) {
                    Text(snap.matchOver ? (snap.winnerIndex == 0 ? "胜 利" : "战 败") : "对决已暂停")
                        .font(.system(size: 24, weight: .black))
                        .foregroundStyle(Color(red: 0.96, green: 0.82, blue: 0.44))
                    Text("Unity URP 暗影引擎")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.72))
                    HStack(spacing: 12) {
                        if !snap.matchOver {
                            Button("继续战斗") {
                                pauseOpen = false
                                unity.togglePause()
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("继续战斗")
                        }
                        Button("再来一局") {
                            pauseOpen = false
                            unity.requestRematch()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("再来一局")
                        Button("返回大厅") {
                            pauseOpen = false
                            unity.pauseUnity(true)
                            if let onExit { onExit() } else { dismiss() }
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .accessibilityLabel("返回大厅")
                    }
                }
                .padding(24)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color(red: 0.88, green: 0.72, blue: 0.38).opacity(0.55), lineWidth: 1)
                )
            }
        }
    }

    private func fighterGauge(
        name: String,
        hp: Int,
        maxHp: Int,
        energy: Int,
        wins: Int,
        ultReady: Bool,
        trailing: Bool
    ) -> some View {
        let hpRatio = min(1.0, max(0.0, Double(hp) / Double(maxHp)))
        let energyRatio = min(1.0, max(0.0, Double(energy) / 100.0))
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 6) {
                if trailing { roundDots(wins: wins) }
                Text(name)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(.white)
                if !trailing { roundDots(wins: wins) }
            }
            GeometryReader { geo in
                ZStack(alignment: trailing ? .trailing : .leading) {
                    Capsule().fill(.black.opacity(0.62))
                    Capsule()
                        .fill(LinearGradient(
                            colors: [Color(red: 0.88, green: 0.22, blue: 0.20), Color(red: 0.98, green: 0.64, blue: 0.22)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: geo.size.width * hpRatio)
                }
                .overlay(Capsule().stroke(.white.opacity(0.28), lineWidth: 1))
            }
            .frame(height: 11)

            GeometryReader { geo in
                ZStack(alignment: trailing ? .trailing : .leading) {
                    Capsule().fill(.black.opacity(0.55))
                    Capsule()
                        .fill(ultReady ? Color(red: 0.42, green: 0.94, blue: 1.0) : Color(red: 0.22, green: 0.62, blue: 0.96))
                        .frame(width: geo.size.width * energyRatio)
                }
            }
            .frame(height: 6)
        }
        .allowsHitTesting(false)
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
