import Foundation
import UIKit

/// 4-tier Apple Silicon & thermal-state performance governor for《裂隙武录》(`BladeRift`).
/// Dynamically scales render cadence, shadow map size, post-processing, and ambient particle load
/// in response to `ProcessInfo.thermalState` so iPhone 13–17 Pro stay locked at silky 60/120fps
/// without thermal throttling or Jetsam memory pressure.
@MainActor
final class DuelPerformanceGovernor: NSObject, ObservableObject {
    enum Tier: String, Equatable, Sendable {
        case ultra120 = "Ultra"
        case high60 = "High"
        case balanced60 = "Balanced"
        case thermalSafe60 = "Thermal"

        var displayName: String {
            switch self {
            case .ultra120: return "极致 120Hz"
            case .high60: return "高清 60Hz"
            case .balanced60: return "均衡 60Hz"
            case .thermalSafe60: return "温控稳帧"
            }
        }
    }

    struct ActiveProfile: Equatable, Sendable {
        let tier: Tier
        let preferredFramesPerSecond: Int
        let scaleMultiplier: CGFloat
        let shadowMapDimension: Int
        let allowsCinematicPostFX: Bool
        let allowsAmbientOcclusion: Bool
        let particleBirthMultiplier: CGFloat
    }

    static let shared = DuelPerformanceGovernor()

    @Published private(set) var thermalState: ProcessInfo.ThermalState
    @Published private(set) var profile: ActiveProfile

    private override init() {
        let initialThermal = ProcessInfo.processInfo.thermalState
        self.thermalState = initialThermal
        self.profile = Self.resolveProfile(
            thermal: initialThermal,
            preference: DuelControlPreferences.shared.graphicsTier
        )
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleThermalChange),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleThermalChange() {
        refresh()
    }

    func refresh() {
        let state = ProcessInfo.processInfo.thermalState
        thermalState = state
        profile = Self.resolveProfile(
            thermal: state,
            preference: DuelControlPreferences.shared.graphicsTier
        )
    }

    static func resolveProfile(
        thermal: ProcessInfo.ThermalState,
        preference: DuelControlPreferences.GraphicsTierPreference
    ) -> ActiveProfile {
        // Hard thermal safety override: never cook the SoC on .serious / .critical thermal states.
        if thermal == .serious || thermal == .critical {
            return makeProfile(for: .thermalSafe60)
        }

        // TV / AirPlay / HDMI low-latency anti-stutter boost: keep GPU headroom free for the hardware video encoder.
        let activeScreenMirrorOrTV = UIScreen.screens.count > 1 || UIScreen.main.isCaptured
        if DuelControlPreferences.shared.tvProjectionBoost && activeScreenMirrorOrTV {
            return ActiveProfile(
                tier: .thermalSafe60,
                preferredFramesPerSecond: 60,
                scaleMultiplier: 0.58,
                shadowMapDimension: 512,
                allowsCinematicPostFX: false,
                allowsAmbientOcclusion: false,
                particleBirthMultiplier: 0.45
            )
        }

        let maxRefresh = UIScreen.main.maximumFramesPerSecond
        let memoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0

        let chosen: Tier
        switch preference {
        case .ultra:
            chosen = maxRefresh >= 120 ? .ultra120 : .high60
        case .high:
            chosen = .high60
        case .balanced:
            chosen = .balanced60
        case .thermalSafe:
            chosen = .thermalSafe60
        case .auto:
            if thermal == .fair {
                chosen = .balanced60
            } else if maxRefresh >= 120 && memoryGB >= 5.5 {
                chosen = .ultra120
            } else if memoryGB >= 3.8 {
                chosen = .high60
            } else {
                chosen = .balanced60
            }
        }
        return makeProfile(for: chosen)
    }

    private static func makeProfile(for tier: Tier) -> ActiveProfile {
        switch tier {
        case .ultra120:
            // Lock SceneKit strictly to 60Hz matching the 60Hz combat clock so ProMotion never wastes
            // 50% GPU rendering duplicate poses or drifting into 80/48Hz beat-frequency judder!
            return ActiveProfile(
                tier: .ultra120,
                preferredFramesPerSecond: 60,
                scaleMultiplier: 0.78,
                shadowMapDimension: 1024,
                allowsCinematicPostFX: true,
                allowsAmbientOcclusion: false,
                particleBirthMultiplier: 0.90
            )
        case .high60:
            return ActiveProfile(
                tier: .high60,
                preferredFramesPerSecond: 60,
                scaleMultiplier: 0.74,
                shadowMapDimension: 1024,
                allowsCinematicPostFX: true,
                allowsAmbientOcclusion: false,
                particleBirthMultiplier: 0.80
            )
        case .balanced60:
            return ActiveProfile(
                tier: .balanced60,
                preferredFramesPerSecond: 60,
                scaleMultiplier: 0.68,
                shadowMapDimension: 1024,
                allowsCinematicPostFX: false,
                allowsAmbientOcclusion: false,
                particleBirthMultiplier: 0.60
            )
        case .thermalSafe60:
            return ActiveProfile(
                tier: .thermalSafe60,
                preferredFramesPerSecond: 60,
                scaleMultiplier: 0.60,
                shadowMapDimension: 512,
                allowsCinematicPostFX: false,
                allowsAmbientOcclusion: false,
                particleBirthMultiplier: 0.35
            )
        }
    }
}
