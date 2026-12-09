import SwiftUI
import UIKit

@main
struct BladeRiftApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            DuelHomeView()
                .preferredColorScheme(.dark)
                .onAppear {
                    DuelMetal3Engine.shared.prewarmPipelinesAsync()
                    DuelGameCenterService.shared.configureSilently()
                    DuelStoreKitService.shared.startListening()
                    DuelCloudSyncStore.shared.pullControlPreferencesInto(DuelControlPreferences.shared)
                }
        }
    }
}

/// Standalone orientation lock delegate for《裂隙武录》(`BladeRift`).
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .landscape
    private var memoryWarningObserver: NSObjectProtocol?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                DuelCascadeurCharacterAsset.evictMemoryCaches()
                DuelEnvironmentAssetCache.evictMemoryCaches()
                DuelHeroPortraitRenderer.shared.evictMemoryCaches()
                DuelAdaptiveBGM.shared.evictInactiveStageBuffers()
                DuelUnityRuntime.handleMemoryWarningIfBooted()
            }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive {
            let cfg = UISceneConfiguration(name: "DuelTelevision", sessionRole: connectingSceneSession.role)
            cfg.delegateClass = DuelTelevisionSceneDelegate.self
            return cfg
        }
        return UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
    }

    @MainActor
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        // Allow transitional/detached VCs, Unity's hidden window, system overlay windows, and portrait-only
        // system modals (ReplayKit/GameKit/StoreKit/camera/scanner) without triggering orientation EXC_CRASH.
        guard let window else { return .all }
        if DuelUnityRuntime.isUnityWindowStatic(window) { return .all }
        if window.windowScene?.session.role == .windowExternalDisplayNonInteractive { return .landscape }
        if window.windowLevel != .normal { return .all }
        if Self.containsPortraitRestrictedSystemModal(window.rootViewController) { return .all }
        return Self.orientationLock
    }

    @MainActor
    private static func containsPortraitRestrictedSystemModal(_ root: UIViewController?) -> Bool {
        guard let root else { return false }
        var stack: [UIViewController] = [root]
        var visited = Set<ObjectIdentifier>()
        while let vc = stack.popLast() {
            guard visited.insert(ObjectIdentifier(vc)).inserted else { continue }
            if vc is UIImagePickerController { return true }
            let cls = NSStringFromClass(type(of: vc))
            if cls.hasPrefix("RP") || cls.hasPrefix("_RP")
                || cls.hasPrefix("GK") || cls.hasPrefix("_GK")
                || cls.hasPrefix("SK") || cls.hasPrefix("VNDocumentCamera") {
                return true
            }
            if let presented = vc.presentedViewController {
                stack.append(presented)
            }
            for child in vc.children {
                stack.append(child)
            }
        }
        return false
    }
}

/// Keeps the standalone game locked to full-screen cinematic landscape orientation.
struct ArenaLandscape: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                Self.requestLandscape(retryRemaining: 2)
            }
    }

    @MainActor
    private static func requestLandscape(retryRemaining: Int) {
        AppDelegate.orientationLock = .landscape
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        for scene in scenes {
            for window in scene.windows where !window.isHidden && !DuelUnityRuntime.isUnityWindowStatic(window) {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in
                guard retryRemaining > 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    requestLandscape(retryRemaining: retryRemaining - 1)
                }
            }
        }
    }
}

/// Minimal design token namespace used by shared Duel SwiftUI views in standalone builds.
enum DS {
    enum Space {
        static let m: CGFloat = 16
    }
    enum Font {
        static let title: SwiftUI.Font = .title2.weight(.bold)
    }
}

/// Local player display name storage for LAN / Game Center multiplayer rooms.
@MainActor
enum GameProfile {
    private static let key = "com.kriswu.bladerift.playerNickname"

    static var nickname: String {
        get { UserDefaults.standard.string(forKey: key) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Identifiable wrapper presenting an active multiplayer `GameRoom`.
struct GameRoomEntry: Identifiable {
    let id = UUID()
    let room: GameRoom
}
