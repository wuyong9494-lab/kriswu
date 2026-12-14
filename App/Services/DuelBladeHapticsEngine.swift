import Foundation
#if canImport(CoreHaptics) && canImport(UIKit)
import CoreHaptics
import UIKit

/// Unified blade haptics facade delegating to `DuelHapticsEngine.shared`'s single off-main-thread
/// `CHHapticEngine` worker (eliminates dual-engine Taptic contention & main-thread XPC stalls).
@MainActor
final class DuelBladeHapticsEngine {
    static let shared = DuelBladeHapticsEngine()

    enum BladeCue: String, Sendable {
        case hiltThud
        case midBladeClang
        case tipSweetspotRing
        case fixedParryResonance
        case wallSplatShockwave
        case riftRushCancel
        case burnoutCrack
        case riftExecution
    }

    var isEnabled: Bool = true

    private init() {}

    func prepareEngineIfNeeded() {
        guard isEnabled else { return }
        DuelHapticsEngine.shared.prepare()
    }

    func playForUnityStyle(style: Int, intensity: Float) {
        guard isEnabled else { return }
        let pattern: DuelHapticsEngine.Pattern
        switch style {
        case 0: pattern = .lightTap
        case 1: pattern = intensity >= 0.92 ? .tipSweetspot : .heavyImpact
        case 2: pattern = .koFinishSlam
        case 3: pattern = .perfectParry
        case 4: pattern = .guardBreakShatter
        case 5: pattern = .shadowSurge
        case 6: pattern = .critClashDoublePulse
        case 7: pattern = .groundBounce
        case 8: pattern = .chargeLock
        case 9: pattern = .blockParry
        case 10: pattern = .enemyBlocked
        case 11: pattern = .perfectEvade
        case 12: pattern = .riftExecution
        case 13: pattern = .tipSweetspot
        case 14: pattern = .katanaSharp
        case 15: pattern = .greatswordDoubleThump
        case 16: pattern = .staffElasticBounce
        case 17: pattern = .beastTripleRake
        case 18: pattern = .deathblowCleave
        default: pattern = .heavyImpact
        }
        DuelHapticsEngine.shared.play(pattern, intensity: intensity)
    }

    func play(_ cue: BladeCue) {
        guard isEnabled else { return }
        switch cue {
        case .hiltThud:
            DuelHapticsEngine.shared.play(.lightTap, intensity: 0.72)
        case .midBladeClang:
            DuelHapticsEngine.shared.play(.heavyImpact, intensity: 0.84)
        case .tipSweetspotRing:
            DuelHapticsEngine.shared.play(.tipSweetspot, intensity: 1.0)
        case .fixedParryResonance:
            DuelHapticsEngine.shared.play(.perfectParry, intensity: 1.0)
        case .wallSplatShockwave:
            DuelHapticsEngine.shared.play(.guardBreakShatter, intensity: 0.96)
        case .riftRushCancel:
            DuelHapticsEngine.shared.play(.shadowSurge, intensity: 0.82)
        case .burnoutCrack:
            DuelHapticsEngine.shared.play(.guardBreakShatter, intensity: 0.92)
        case .riftExecution:
            DuelHapticsEngine.shared.play(.riftExecution, intensity: 1.0)
        }
    }
}
#else
@MainActor
final class DuelBladeHapticsEngine {
    static let shared = DuelBladeHapticsEngine()
    var isEnabled: Bool = true
    private init() {}
    func prepareEngineIfNeeded() {}
    func playForUnityStyle(style: Int, intensity: Float) {}
}
#endif
