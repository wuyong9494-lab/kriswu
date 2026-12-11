import Foundation
#if canImport(CoreHaptics) && canImport(UIKit)
import CoreHaptics
import UIKit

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
    }

    private var engine: CHHapticEngine?
    private let isSupported: Bool
    var isEnabled: Bool = true

    private init() {
        isSupported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    func prepareEngineIfNeeded() {
        guard isSupported, engine == nil else { return }
        do {
            let newEngine = try CHHapticEngine()
            newEngine.playsHapticsOnly = true
            newEngine.isAutoShutdownEnabled = true
            newEngine.stoppedHandler = { _ in
                Task { @MainActor in
                    DuelBladeHapticsEngine.shared.handleEngineStopped()
                }
            }
            newEngine.resetHandler = {
                Task { @MainActor in
                    DuelBladeHapticsEngine.shared.handleEngineReset()
                }
            }
            try newEngine.start()
            engine = newEngine
        } catch {
            engine = nil
        }
    }

    fileprivate func handleEngineStopped() {
        engine = nil
    }

    fileprivate func handleEngineReset() {
        try? engine?.start()
    }

    func playForUnityStyle(style: Int, intensity: Float) {
        let cue: BladeCue
        switch style {
        case 0: cue = .hiltThud
        case 1: cue = intensity >= 0.92 ? .tipSweetspotRing : .midBladeClang
        case 2: cue = .burnoutCrack
        case 3, 9: cue = .fixedParryResonance
        case 4, 7: cue = .wallSplatShockwave
        case 5, 11: cue = .riftRushCancel
        default: cue = .midBladeClang
        }
        play(cue)
    }

    func play(_ cue: BladeCue) {
        guard isEnabled, isSupported else { return }
        prepareEngineIfNeeded()
        guard let engine else { return }
        do {
            let pattern = try buildPattern(for: cue)
            try engine.start()
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {}
    }

    private func buildPattern(for cue: BladeCue) throws -> CHHapticPattern {
        let events: [CHHapticEvent]
        switch cue {
        case .hiltThud:
            events = [
                transient(0.72, 0.18, 0.0),
                continuous(0.42, 0.12, 0.01, 0.07)
            ]
        case .midBladeClang:
            events = [
                transient(0.84, 0.62, 0.0),
                continuous(0.34, 0.55, 0.015, 0.08)
            ]
        case .tipSweetspotRing:
            events = [
                transient(1.00, 0.96, 0.0),
                continuous(0.52, 0.88, 0.01, 0.13)
            ]
        case .fixedParryResonance:
            events = [
                transient(1.00, 1.00, 0.0),
                transient(0.82, 0.92, 0.045),
                continuous(0.46, 0.85, 0.05, 0.16)
            ]
        case .wallSplatShockwave:
            events = [
                transient(1.00, 0.30, 0.0),
                continuous(0.88, 0.22, 0.02, 0.22),
                transient(0.70, 0.55, 0.15)
            ]
        case .riftRushCancel:
            events = [
                transient(0.65, 0.82, 0.0),
                transient(0.78, 0.90, 0.035)
            ]
        case .burnoutCrack:
            events = [
                transient(0.95, 0.70, 0.0),
                continuous(0.68, 0.35, 0.03, 0.20)
            ]
        }
        return try CHHapticPattern(events: events, parameters: [])
    }

    private func transient(_ intensity: Float, _ sharpness: Float, _ time: TimeInterval) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: time
        )
    }

    private func continuous(_ intensity: Float, _ sharpness: Float, _ time: TimeInterval, _ duration: TimeInterval) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: time,
            duration: duration
        )
    }
}
#else
@MainActor
final class DuelBladeHapticsEngine {
    static let shared = DuelBladeHapticsEngine()
    private init() {}
    func prepareEngineIfNeeded() {}
    func playForUnityStyle(style: Int, intensity: Float) {}
}
#endif
