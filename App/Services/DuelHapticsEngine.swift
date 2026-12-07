import CoreHaptics
import QuartzCore
import UIKit

/// Tiered martial-arts combat haptics powered by CoreHaptics (`CHHapticEngine`) with
/// crisp transient/continuous patterns and automatic UIKit fallback on devices or
/// simulators where CoreHaptics is unavailable.
@MainActor
final class DuelHapticsEngine {
    enum Pattern: CaseIterable, Hashable, Sendable {
        case lightTap
        case blockParry
        case perfectParry
        case perfectEvade
        case chargeLock
        case uiTick
        case heavyImpact
        case critClashDoublePulse
        case guardBreakShatter
        case shadowSurge
        case groundBounce
        case koFinishSlam
    }

    static let shared = DuelHapticsEngine()

    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool
    private var engineStarted = false
    private let fallbackLight = UIImpactFeedbackGenerator(style: .light)
    private let fallbackMedium = UIImpactFeedbackGenerator(style: .medium)
    private let fallbackHeavy = UIImpactFeedbackGenerator(style: .heavy)
    private let fallbackRigid = UIImpactFeedbackGenerator(style: .rigid)
    private let fallbackSoft = UIImpactFeedbackGenerator(style: .soft)
    private let fallbackNotify = UINotificationFeedbackGenerator()

    private init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepareEngineIfNeeded()
    }

    func prepare() {
        guard supportsHaptics else {
            fallbackLight.prepare()
            fallbackMedium.prepare()
            fallbackHeavy.prepare()
            fallbackRigid.prepare()
            return
        }
        prepareEngineIfNeeded()
        startEngineIfNeeded()
        prewarmPlayersIfNeeded()
    }

    private var cachedPlayers: [Pattern: CHHapticPatternPlayer] = [:]
    private var lastPlayTimestamp: CFTimeInterval = 0
    private var lastPlayPriority: Int = 0

    private static func priority(for pattern: Pattern) -> Int {
        switch pattern {
        case .koFinishSlam: return 5
        case .perfectParry, .guardBreakShatter: return 4
        case .critClashDoublePulse, .shadowSurge: return 3
        case .heavyImpact, .perfectEvade, .chargeLock: return 2
        case .blockParry, .groundBounce: return 1
        case .lightTap, .uiTick: return 0
        }
    }

    func play(_ pattern: Pattern, intensity: Float = 1.0) {
        guard DuelControlPreferences.shared.hapticsEnabled else { return }
        let now = CACurrentMediaTime()
        let prio = Self.priority(for: pattern)
        // Priority preemption: higher-tier impact (e.g. KO finish or Crit/Parry arriving 2ms after a light hit)
        // ALWAYS breaks through the dedup window instead of being silently dropped!
        let minGap: CFTimeInterval = prio >= 4 ? 0.008 : 0.022
        if now - lastPlayTimestamp < minGap && prio <= lastPlayPriority { return }
        lastPlayTimestamp = now
        lastPlayPriority = prio
        let scale = max(0.2, min(1.0, intensity))
        if supportsHaptics, playCoreHaptic(pattern, scale: scale) {
            return
        }
        playFallback(pattern, scale: scale)
    }

    private func prepareEngineIfNeeded() {
        guard supportsHaptics, engine == nil else { return }
        do {
            let hapticEngine = try CHHapticEngine()
            hapticEngine.playsHapticsOnly = true
            hapticEngine.isAutoShutdownEnabled = false
            hapticEngine.stoppedHandler = { [weak self] _ in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    self?.engineStarted = false
                    self?.cachedPlayers.removeAll()
                }
            }
            hapticEngine.resetHandler = { [weak self] in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    self?.engineStarted = false
                    self?.cachedPlayers.removeAll()
                    self?.startEngineIfNeeded()
                    self?.prewarmPlayersIfNeeded()
                }
            }
            engine = hapticEngine
        } catch {
            engine = nil
        }
    }

    private func startEngineIfNeeded() {
        guard supportsHaptics, let engine, !engineStarted else { return }
        do {
            try engine.start()
            engineStarted = true
        } catch {
            engineStarted = false
        }
    }

    private func prewarmPlayersIfNeeded() {
        guard supportsHaptics, let engine, engineStarted else { return }
        for pattern in Pattern.allCases where cachedPlayers[pattern] == nil {
            if let player = buildCoreHapticPlayer(pattern, engine: engine, scale: 1.0) {
                cachedPlayers[pattern] = player
            }
        }
    }

    private func playCoreHaptic(_ pattern: Pattern, scale: Float) -> Bool {
        prepareEngineIfNeeded()
        startEngineIfNeeded()
        guard let engine, engineStarted else { return false }
        let dynamicIntensity = CHHapticDynamicParameter(
            parameterID: .hapticIntensityControl,
            value: scale,
            relativeTime: 0
        )
        if let cached = cachedPlayers[pattern] {
            do {
                try cached.sendParameters([dynamicIntensity], atTime: CHHapticTimeImmediate)
                try cached.start(atTime: CHHapticTimeImmediate)
                return true
            } catch {
                cachedPlayers.removeValue(forKey: pattern)
            }
        }
        guard let player = buildCoreHapticPlayer(pattern, engine: engine, scale: 1.0) else { return false }
        cachedPlayers[pattern] = player
        do {
            try player.sendParameters([dynamicIntensity], atTime: CHHapticTimeImmediate)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            cachedPlayers.removeValue(forKey: pattern)
            return false
        }
    }

    private func buildCoreHapticPlayer(_ pattern: Pattern, engine: CHHapticEngine, scale: Float) -> CHHapticPatternPlayer? {
        func level(_ base: Float) -> Float { max(0.08, min(1.0, base * scale)) }
        let events: [CHHapticEvent]
        var parameterCurves: [CHHapticParameterCurve] = []
        switch pattern {
        case .lightTap:
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.54)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.48),
                    ],
                    relativeTime: 0
                )
            ]
        case .blockParry:
            // Metallic sharp steel parry ring: crisp high-sharpness ping + quick resonance decay
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.78)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.94),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.38)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85),
                    ],
                    relativeTime: 0.015,
                    duration: 0.065
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.015, value: 1.0),
                        .init(relativeTime: 0.080, value: 0.05),
                    ],
                    relativeTime: 0
                )
            ]
        case .perfectParry:
            // Crisp Sekiro-grade steel deflect: ultra-sharp double ring + shimmering resonance tail
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 1.0),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.88)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.96),
                    ],
                    relativeTime: 0.036
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.46)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90),
                    ],
                    relativeTime: 0.042,
                    duration: 0.11
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.042, value: 1.0),
                        .init(relativeTime: 0.152, value: 0.04),
                    ],
                    relativeTime: 0
                )
            ]
        case .perfectEvade:
            // Weightless bullet-time swoosh: soft rising air pulse followed by crisp time-slip snap
            events = [
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.48)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.32),
                    ],
                    relativeTime: 0,
                    duration: 0.095
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.84)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.88),
                    ],
                    relativeTime: 0.048
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.0, value: 0.25),
                        .init(relativeTime: 0.055, value: 1.0),
                        .init(relativeTime: 0.095, value: 0.08),
                    ],
                    relativeTime: 0
                )
            ]
        case .chargeLock:
            // Crisp mechanical detent when a heavy charge reaches 100% full power
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.76)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.92),
                    ],
                    relativeTime: 0
                )
            ]
        case .uiTick:
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.36)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.72),
                    ],
                    relativeTime: 0
                )
            ]
        case .heavyImpact:
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.95)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.62),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.60)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.24),
                    ],
                    relativeTime: 0.018,
                    duration: 0.105
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.018, value: 1.0),
                        .init(relativeTime: 0.123, value: 0.04),
                    ],
                    relativeTime: 0
                )
            ]
        case .critClashDoublePulse:
            // Signature fighting-game double-pulse for crits, blade clashes, counter-hits & shadow finishes
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.95),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.96)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.42),
                    ],
                    relativeTime: 0.058
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.66)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.22),
                    ],
                    relativeTime: 0.065,
                    duration: 0.135
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.065, value: 1.0),
                        .init(relativeTime: 0.200, value: 0.03),
                    ],
                    relativeTime: 0
                )
            ]
        case .guardBreakShatter:
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.88),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.84)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.72),
                    ],
                    relativeTime: 0.045
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.56)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.18),
                    ],
                    relativeTime: 0.08,
                    duration: 0.15
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.08, value: 1.0),
                        .init(relativeTime: 0.23, value: 0.04),
                    ],
                    relativeTime: 0
                )
            ]
        case .shadowSurge:
            events = [
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.76)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.28),
                    ],
                    relativeTime: 0,
                    duration: 0.20
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.96)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.82),
                    ],
                    relativeTime: 0.14
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.0, value: 0.30),
                        .init(relativeTime: 0.14, value: 1.0),
                        .init(relativeTime: 0.20, value: 0.08),
                    ],
                    relativeTime: 0
                )
            ]
        case .groundBounce:
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.64)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.20),
                    ],
                    relativeTime: 0
                )
            ]
        case .koFinishSlam:
            // SF4 cinematic KO finisher: thunderous steel strike + slow-mo sub-bass shockwave decay
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.92),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.30),
                    ],
                    relativeTime: 0.065
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.84)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.16),
                    ],
                    relativeTime: 0.075,
                    duration: 0.32
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.075, value: 1.0),
                        .init(relativeTime: 0.220, value: 0.42),
                        .init(relativeTime: 0.395, value: 0.02),
                    ],
                    relativeTime: 0
                )
            ]
        }
        do {
            let hapticPattern = try CHHapticPattern(events: events, parameterCurves: parameterCurves)
            return try engine.makePlayer(with: hapticPattern)
        } catch {
            return nil
        }
    }

    private func playFallback(_ pattern: Pattern, scale: Float) {
        let s = CGFloat(scale)
        switch pattern {
        case .lightTap:
            fallbackLight.impactOccurred(intensity: 0.56 * s)
        case .blockParry:
            fallbackRigid.impactOccurred(intensity: 0.72 * s)
        case .perfectParry:
            fallbackRigid.impactOccurred(intensity: 1.0 * s)
            fallbackNotify.notificationOccurred(.success)
        case .perfectEvade:
            fallbackSoft.impactOccurred(intensity: 0.75 * s)
            fallbackRigid.impactOccurred(intensity: 0.82 * s)
        case .chargeLock:
            fallbackRigid.impactOccurred(intensity: 0.78 * s)
        case .uiTick:
            fallbackLight.impactOccurred(intensity: 0.40 * s)
        case .heavyImpact:
            fallbackHeavy.impactOccurred(intensity: 0.92 * s)
        case .critClashDoublePulse:
            fallbackRigid.impactOccurred(intensity: 1.0 * s)
            fallbackHeavy.impactOccurred(intensity: 0.95 * s)
        case .guardBreakShatter:
            fallbackNotify.notificationOccurred(.warning)
            fallbackHeavy.impactOccurred(intensity: 0.95 * s)
        case .shadowSurge:
            fallbackMedium.impactOccurred(intensity: 0.82 * s)
        case .groundBounce:
            fallbackSoft.impactOccurred(intensity: 0.62 * s)
        case .koFinishSlam:
            fallbackHeavy.impactOccurred(intensity: 1.0 * s)
            fallbackNotify.notificationOccurred(.error)
        }
    }
}
