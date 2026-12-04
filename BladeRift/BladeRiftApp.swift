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

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}

/// Keeps the standalone game locked to full-screen cinematic landscape orientation.
struct ArenaLandscape: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                AppDelegate.orientationLock = .landscape
                if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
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
