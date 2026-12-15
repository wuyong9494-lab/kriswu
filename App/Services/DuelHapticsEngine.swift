import CoreHaptics
import GameController
import QuartzCore
import UIKit

/// Sendable wrapper to hop a `GCController` reference from `@MainActor` to the serial CoreHaptics queue
/// without triggering Swift 6 strict-concurrency diagnostics.
private struct HapticsControllerBox: @unchecked Sendable {
    let controller: GCController?
}

/// Dedicated serial CoreHaptics worker outside `@MainActor` so `CHHapticEngine.start()`,
/// `sendParameters`, and `player.start()` NEVER block the UI thread on `hapticd` XPC IPC.
/// Drives BOTH iPhone Taptic Engine and connected DualSense / Xbox / Backbone `GCDeviceHaptics`.
private final class DuelCoreHapticsWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.wumind.duel.corehaptics", qos: .userInteractive)
    private let supportsDeviceHaptics: Bool
    private var engine: CHHapticEngine?
    private var engineStarted = false
    private var isAppActive = true
    private var cachedPlayers: [DuelHapticsEngine.Pattern: CHHapticPatternPlayer] = [:]
    private var controllerEngine: CHHapticEngine?
    private var controllerEngineID: ObjectIdentifier?
    private var controllerEngineStarted = false
    private var cachedControllerPlayers: [DuelHapticsEngine.Pattern: CHHapticPatternPlayer] = [:]

    init(supportsDeviceHaptics: Bool) {
        self.supportsDeviceHaptics = supportsDeviceHaptics
    }

    func setAppActive(_ active: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.isAppActive = active
            if !active {
                self.engineStarted = false
                self.cachedPlayers.removeAll()
                self.engine?.stop(completionHandler: nil)
                self.controllerEngineStarted = false
                self.cachedControllerPlayers.removeAll()
                self.controllerEngine?.stop(completionHandler: nil)
            } else if self.supportsDeviceHaptics, self.engine != nil {
                self.startEngineIfNeededLocked()
                self.prewarmPlayersIfNeededLocked()
            }
        }
    }

    func prepare() {
        queue.async { [weak self] in
            guard let self, self.isAppActive, self.supportsDeviceHaptics else { return }
            self.prepareEngineIfNeededLocked()
            self.startEngineIfNeededLocked()
            self.prewarmPlayersIfNeededLocked()
        }
    }

    func play(_ pattern: DuelHapticsEngine.Pattern, scale: Float, gamepad: HapticsControllerBox = HapticsControllerBox(controller: nil)) {
        queue.async { [weak self] in
            guard let self, self.isAppActive else { return }
            self.playOnControllerLocked(gamepad.controller, pattern: pattern, scale: scale)
            guard self.supportsDeviceHaptics else { return }
            self.prepareEngineIfNeededLocked()
            self.startEngineIfNeededLocked()
            guard let engine = self.engine, self.engineStarted else { return }
            let dynamicIntensity = CHHapticDynamicParameter(
                parameterID: .hapticIntensityControl,
                value: scale,
                relativeTime: 0
            )
            if let cached = self.cachedPlayers[pattern] {
                do {
                    // Stop any in-flight continuous envelope before re-triggering at immediate time.
                    try? cached.stop(atTime: CHHapticTimeImmediate)
                    try cached.sendParameters([dynamicIntensity], atTime: CHHapticTimeImmediate)
                    try cached.start(atTime: CHHapticTimeImmediate)
                    return
                } catch {
                    self.cachedPlayers.removeValue(forKey: pattern)
                }
            }
            guard let player = DuelHapticsEngine.buildCoreHapticPlayer(pattern, engine: engine, scale: 1.0) else { return }
            self.cachedPlayers[pattern] = player
            do {
                try player.sendParameters([dynamicIntensity], atTime: CHHapticTimeImmediate)
                try player.start(atTime: CHHapticTimeImmediate)
            } catch {
                self.cachedPlayers.removeValue(forKey: pattern)
            }
        }
    }

    private func playOnControllerLocked(_ gamepad: GCController?, pattern: DuelHapticsEngine.Pattern, scale: Float) {
        guard let gamepad, let deviceHaptics = gamepad.haptics else {
            if controllerEngine != nil {
                controllerEngine?.stop(completionHandler: nil)
                controllerEngine = nil
                controllerEngineID = nil
                controllerEngineStarted = false
                cachedControllerPlayers.removeAll()
            }
            return
        }
        let padId = ObjectIdentifier(gamepad)
        if controllerEngineID != padId || controllerEngine == nil {
            controllerEngine?.stop(completionHandler: nil)
            controllerEngine = nil
            controllerEngineStarted = false
            cachedControllerPlayers.removeAll()
            let locality: GCHapticsLocality = deviceHaptics.supportedLocalities.contains(.handles)
                ? .handles
                : .default
            if let created = deviceHaptics.createEngine(withLocality: locality) {
                created.playsHapticsOnly = true
                created.isAutoShutdownEnabled = true
                created.stoppedHandler = { [weak self] _ in
                    self?.queue.async { [weak self] in
                        self?.controllerEngineStarted = false
                        self?.cachedControllerPlayers.removeAll()
                    }
                }
                created.resetHandler = { [weak self] in
                    self?.queue.async { [weak self] in
                        self?.controllerEngineStarted = false
                        self?.cachedControllerPlayers.removeAll()
                    }
                }
                controllerEngine = created
                controllerEngineID = padId
            }
        }
        guard let cEngine = controllerEngine else { return }
        if !controllerEngineStarted {
            do {
                try cEngine.start()
                controllerEngineStarted = true
            } catch {
                controllerEngineStarted = false
                return
            }
        }
        let dynamicIntensity = CHHapticDynamicParameter(
            parameterID: .hapticIntensityControl,
            value: max(0.25, min(1.0, scale)),
            relativeTime: 0
        )
        if let cached = cachedControllerPlayers[pattern] {
            do {
                try? cached.stop(atTime: CHHapticTimeImmediate)
                try cached.sendParameters([dynamicIntensity], atTime: CHHapticTimeImmediate)
                try cached.start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                cachedControllerPlayers.removeValue(forKey: pattern)
            }
        }
        guard let player = DuelHapticsEngine.buildCoreHapticPlayer(pattern, engine: cEngine, scale: 1.0) else { return }
        cachedControllerPlayers[pattern] = player
        do {
            try player.sendParameters([dynamicIntensity], atTime: CHHapticTimeImmediate)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            cachedControllerPlayers.removeValue(forKey: pattern)
        }
    }

    private func prepareEngineIfNeededLocked() {
        guard engine == nil else { return }
        do {
            let hapticEngine = try CHHapticEngine()
            hapticEngine.playsHapticsOnly = true
            hapticEngine.isAutoShutdownEnabled = false
            hapticEngine.stoppedHandler = { [weak self] _ in
                guard let self else { return }
                self.queue.async { [weak self] in
                    self?.engineStarted = false
                    self?.cachedPlayers.removeAll()
                }
            }
            hapticEngine.resetHandler = { [weak self] in
                guard let self else { return }
                self.queue.async { [weak self] in
                    guard let self else { return }
                    self.engineStarted = false
                    self.cachedPlayers.removeAll()
                    // Never restart CHHapticEngine while app is suspended/backgrounded.
                    guard self.isAppActive else { return }
                    self.startEngineIfNeededLocked()
                    self.prewarmPlayersIfNeededLocked()
                }
            }
            engine = hapticEngine
        } catch {
            engine = nil
        }
    }

    private func startEngineIfNeededLocked() {
        guard isAppActive, let engine, !engineStarted else { return }
        do {
            try engine.start()
            engineStarted = true
        } catch {
            engineStarted = false
        }
    }

    private func prewarmPlayersIfNeededLocked() {
        guard isAppActive, let engine, engineStarted else { return }
        for pattern in DuelHapticsEngine.Pattern.allCases where cachedPlayers[pattern] == nil {
            if let player = DuelHapticsEngine.buildCoreHapticPlayer(pattern, engine: engine, scale: 1.0) {
                cachedPlayers[pattern] = player
            }
        }
    }
}

/// Tiered martial-arts combat haptics powered by CoreHaptics (`CHHapticEngine`) with
/// crisp transient/continuous patterns and automatic UIKit fallback on devices or
/// simulators where CoreHaptics is unavailable.
@MainActor
final class DuelHapticsEngine {
    enum Pattern: CaseIterable, Hashable, Sendable {
        case lightTap
        case blockParry
        case enemyBlocked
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
        case riftExecution
        case tipSweetspot
        case katanaSharp
        case greatswordDoubleThump
        case staffElasticBounce
        case beastTripleRake
        case deathblowCleave
    }

    static let shared = DuelHapticsEngine()

    private let supportsHaptics: Bool
    private let worker: DuelCoreHapticsWorker?
    private let fallbackLight = UIImpactFeedbackGenerator(style: .light)
    private let fallbackMedium = UIImpactFeedbackGenerator(style: .medium)
    private let fallbackHeavy = UIImpactFeedbackGenerator(style: .heavy)
    private let fallbackRigid = UIImpactFeedbackGenerator(style: .rigid)
    private let fallbackSoft = UIImpactFeedbackGenerator(style: .soft)
    private let fallbackNotify = UINotificationFeedbackGenerator()
    private var lifecycleTokens: [NSObjectProtocol] = []

    private init() {
        let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        self.supportsHaptics = supported
        let coreWorker = DuelCoreHapticsWorker(supportsDeviceHaptics: supported)
        self.worker = coreWorker
        coreWorker.setAppActive(UIApplication.shared.applicationState == .active)
        let center = NotificationCenter.default
        lifecycleTokens.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            coreWorker.setAppActive(false)
        })
        lifecycleTokens.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            coreWorker.setAppActive(false)
        })
        lifecycleTokens.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            coreWorker.setAppActive(true)
        })
    }

    func prepare() {
        guard supportsHaptics else {
            fallbackLight.prepare()
            fallbackMedium.prepare()
            fallbackHeavy.prepare()
            fallbackRigid.prepare()
            return
        }
        worker?.prepare()
    }

    private var lastPlayTimestamp: CFTimeInterval = 0
    private var lastPlayPriority: Int = 0

    private static func priority(for pattern: Pattern) -> Int {
        switch pattern {
        case .koFinishSlam, .riftExecution, .deathblowCleave: return 5
        case .perfectParry, .guardBreakShatter: return 4
        case .critClashDoublePulse, .shadowSurge, .tipSweetspot, .greatswordDoubleThump: return 3
        case .heavyImpact, .perfectEvade, .chargeLock, .katanaSharp, .staffElasticBounce, .beastTripleRake: return 2
        case .blockParry, .enemyBlocked, .groundBounce: return 1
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
        let hapticPad = GCController.controllers().first(where: { $0.haptics != nil })
        if let worker {
            worker.play(pattern, scale: scale, gamepad: HapticsControllerBox(controller: hapticPad))
            if supportsHaptics {
                return
            }
        }
        playFallback(pattern, scale: scale)
    }

    nonisolated fileprivate static func buildCoreHapticPlayer(_ pattern: Pattern, engine: CHHapticEngine, scale: Float) -> CHHapticPatternPlayer? {
        func level(_ base: Float) -> Float { max(0.08, min(1.0, base * scale)) }
        let events: [CHHapticEvent]
        var parameterCurves: [CHHapticParameterCurve] = []
        switch pattern {
        case .lightTap:
            // Visceral blade-on-armor crisp snap + 18ms chest-thud body impact!
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.74)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.66),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.42)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.28),
                    ],
                    relativeTime: 0.018
                ),
            ]
        case .enemyBlocked:
            // Dull metallic guard-recoil thud when the opponent blocks our strike (distinct from player's crisp blockParry!)
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.58)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.56),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.32)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.36),
                    ],
                    relativeTime: 0.026
                ),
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
        case .riftExecution:
            // GOTY 753 Posture-Break Rift Execution: razor slash transient -> 52ms breath -> seismic shockwave
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.98),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.40),
                    ],
                    relativeTime: 0.052
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.76)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.24),
                    ],
                    relativeTime: 0.060,
                    duration: 0.22
                ),
            ]
        case .tipSweetspot:
            // Razor blade-tip sweetspot: crisp crystalline edge ping + harmonic ring tail
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.96)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.96),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.42)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.86),
                    ],
                    relativeTime: 0.012,
                    duration: 0.085
                ),
            ]
        case .katanaSharp:
            // Wu Yong Odachi / Katana: ultra-crisp 45ms high-sharpness steel cleave (0.92 sharpness)
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.92)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.92),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.36)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.88),
                    ],
                    relativeTime: 0.008,
                    duration: 0.045
                ),
            ]
        case .greatswordDoubleThump:
            // Xu Xiao Greatsword: iron hammer low-end impact + 120ms seismic follow-through shock
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.72)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.22),
                    ],
                    relativeTime: 0.016,
                    duration: 0.120
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.82)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.28),
                    ],
                    relativeTime: 0.072
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.016, value: 1.0),
                        .init(relativeTime: 0.136, value: 0.06),
                    ],
                    relativeTime: 0
                )
            ]
        case .staffElasticBounce:
            // Sun Deng Golden Staff: 3-tap decaying elastic wooden-gold rebound (sharpness 0.55)
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.90)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.62)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.58),
                    ],
                    relativeTime: 0.038
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.36)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.62),
                    ],
                    relativeTime: 0.072
                ),
            ]
        case .beastTripleRake:
            // Liu Quanwei Abyssal Claws: 3x22ms staggered razor-sharp raking pulses
            events = [
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.84)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.88),
                    ],
                    relativeTime: 0
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.92)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90),
                    ],
                    relativeTime: 0.022
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.98)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.84),
                    ],
                    relativeTime: 0.044
                ),
            ]
        case .deathblowCleave:
            // GOTY Sprint 1 Cinematic Posture-Break Deathblow: razor sheath snap -> breath -> thunderous sub-bass cleave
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
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.92),
                    ],
                    relativeTime: 0.046
                ),
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(1.0)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.24),
                    ],
                    relativeTime: 0.110
                ),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: level(0.88)),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.18),
                    ],
                    relativeTime: 0.118,
                    duration: 0.28
                ),
            ]
            parameterCurves = [
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0.118, value: 1.0),
                        .init(relativeTime: 0.260, value: 0.45),
                        .init(relativeTime: 0.398, value: 0.03),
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
        case .enemyBlocked:
            fallbackMedium.impactOccurred(intensity: 0.58 * s)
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
        case .riftExecution:
            fallbackRigid.impactOccurred(intensity: 1.0 * s)
            fallbackHeavy.impactOccurred(intensity: 1.0 * s)
        case .tipSweetspot:
            fallbackRigid.impactOccurred(intensity: 0.92 * s)
        case .katanaSharp:
            fallbackRigid.impactOccurred(intensity: 0.90 * s)
        case .greatswordDoubleThump:
            fallbackHeavy.impactOccurred(intensity: 1.0 * s)
        case .staffElasticBounce:
            fallbackMedium.impactOccurred(intensity: 0.84 * s)
        case .beastTripleRake:
            fallbackRigid.impactOccurred(intensity: 0.88 * s)
        case .deathblowCleave:
            fallbackRigid.impactOccurred(intensity: 1.0 * s)
            fallbackHeavy.impactOccurred(intensity: 1.0 * s)
            fallbackNotify.notificationOccurred(.error)
        }
    }
}
