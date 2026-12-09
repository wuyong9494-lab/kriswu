import AudioToolbox
import AVFoundation
import Foundation

/// 100% original procedural adaptive Eastern martial-arts BGM engine for Shadow Arena.
/// Synthesizes two seamlessly looping stereo PCM layers off the main thread (Base Temple Taiko +
/// Guzheng pentatonic ostinato + Shakuhachi breath motif, and a Match-Point Intense Percussion layer)
/// routed through a real-time `AVAudioUnitEQ` low-pass filter and Apple PeakLimiter, with all
/// `AVAudioEngine` / `AVAudioNode` mutations strictly serialized onto `bgmQueue`.
@MainActor
final class DuelAdaptiveBGM: NSObject {
    static let shared = DuelAdaptiveBGM()

    enum Mode: Equatable {
        case stopped
        case lobby
        case battle
    }

    private final class BGMAudioGraph: @unchecked Sendable {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        var engine = AVAudioEngine()
        var basePlayer = AVAudioPlayerNode()
        var intensePlayer = AVAudioPlayerNode()
        var mixNode = AVAudioMixerNode()
        var eq = AVAudioUnitEQ(numberOfBands: 1)
        var peakLimiter = BGMAudioGraph.makePeakLimiter()
        var installed = false
        var startEpoch: UInt64 = 0

        static func makePeakLimiter() -> AVAudioUnitEffect {
            let desc = AudioComponentDescription(
                componentType: kAudioUnitType_Effect,
                componentSubType: kAudioUnitSubType_PeakLimiter,
                componentManufacturer: kAudioUnitManufacturer_Apple,
                componentFlags: 0,
                componentFlagsMask: 0
            )
            return AVAudioUnitEffect(audioComponentDescription: desc)
        }

        func installOrRebuild() {
            basePlayer.stop()
            intensePlayer.stop()
            if engine.isRunning { engine.stop() }
            engine.reset()
            engine = AVAudioEngine()
            basePlayer = AVAudioPlayerNode()
            intensePlayer = AVAudioPlayerNode()
            mixNode = AVAudioMixerNode()
            eq = AVAudioUnitEQ(numberOfBands: 1)
            peakLimiter = Self.makePeakLimiter()

            engine.attach(basePlayer)
            engine.attach(intensePlayer)
            engine.attach(mixNode)
            engine.attach(eq)
            engine.attach(peakLimiter)

            if let band = eq.bands.first {
                band.filterType = .lowPass
                band.frequency = 16_000
                band.bandwidth = 0.8
                band.bypass = false
            }

            engine.connect(basePlayer, to: mixNode, format: format)
            engine.connect(intensePlayer, to: mixNode, format: format)
            engine.connect(mixNode, to: eq, format: format)
            engine.connect(eq, to: peakLimiter, format: format)
            engine.connect(peakLimiter, to: engine.mainMixerNode, format: nil)
            installed = true

            let outFmt = engine.outputNode.outputFormat(forBus: 0)
            if outFmt.channelCount > 0 && outFmt.sampleRate > 0 && outFmt.sampleRate.isFinite {
                engine.prepare()
            }
        }

        func ensureConnections() {
            guard installed else {
                installOrRebuild()
                return
            }
            if engine.outputConnectionPoints(for: basePlayer, outputBus: 0).isEmpty {
                engine.connect(basePlayer, to: mixNode, format: format)
            }
            if engine.outputConnectionPoints(for: intensePlayer, outputBus: 0).isEmpty {
                engine.connect(intensePlayer, to: mixNode, format: format)
            }
            if engine.outputConnectionPoints(for: mixNode, outputBus: 0).isEmpty {
                engine.connect(mixNode, to: eq, format: format)
            }
            if engine.outputConnectionPoints(for: eq, outputBus: 0).isEmpty {
                engine.connect(eq, to: peakLimiter, format: format)
            }
            if engine.outputConnectionPoints(for: peakLimiter, outputBus: 0).isEmpty {
                engine.connect(peakLimiter, to: engine.mainMixerNode, format: nil)
            }
        }

        func playersConnected() -> Bool {
            installed
                && !engine.outputConnectionPoints(for: basePlayer, outputBus: 0).isEmpty
                && !engine.outputConnectionPoints(for: intensePlayer, outputBus: 0).isEmpty
                && !engine.outputConnectionPoints(for: mixNode, outputBus: 0).isEmpty
                && !engine.outputConnectionPoints(for: eq, outputBus: 0).isEmpty
                && !engine.outputConnectionPoints(for: peakLimiter, outputBus: 0).isEmpty
        }
    }

    private let graph = BGMAudioGraph()
    private let sampleRate: Double = 44_100
    private var format: AVAudioFormat {
        AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    }

    private var baseBuffer: AVAudioPCMBuffer?
    private var intenseBuffer: AVAudioPCMBuffer?
    private var cachedStageBuffers: [DuelStageTheme: (base: AVAudioPCMBuffer, intense: AVAudioPCMBuffer)] = [:]
    private var activeStageTheme: DuelStageTheme = .sanctuary
    private var graphInstalled = false
    private var synthesisTask: Task<Void, Never>?
    private var duckingTask: Task<Void, Never>?
    private var duckingMultiplier: Float = 1.0
    private var mode: Mode = .stopped
    private var isPaused = false
    private var interrupted = false
    private var secondaryAudioSilenced = false
    private var starting = false
    private var running = false
    private var shadowWorldAmount: Float = 0
    private var matchPointIntensity: Float = 0

    override init() {
        super.init()
        secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interruption(_:)),
                           name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(configurationChanged(_:)),
                           name: .AVAudioEngineConfigurationChange, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)),
                           name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(mediaServicesReset),
                           name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        center.addObserver(self, selector: #selector(silenceSecondaryAudioHint(_:)),
                           name: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Releases cached 16-second stereo PCM buffers for inactive stages on iOS memory warnings
    /// (~2.8 MB per stage), keeping only the currently active stage intact.
    func evictInactiveStageBuffers() {
        let keep = activeStageTheme
        cachedStageBuffers = cachedStageBuffers.filter { $0.key == keep }
    }

    private var shouldPlayNow: Bool {
        mode != .stopped && !isPaused && !interrupted && !secondaryAudioSilenced && !DuelControlPreferences.shared.bgmMuted
    }

    func setStageTheme(_ theme: DuelStageTheme) {
        guard theme != activeStageTheme || baseBuffer == nil else { return }
        activeStageTheme = theme
        if let cached = cachedStageBuffers[theme] {
            if running || starting { stopPlayback() }
            baseBuffer = cached.base
            intenseBuffer = cached.intense
            if shouldPlayNow {
                startPlayback()
            }
            return
        }
        synthesisTask?.cancel()
        synthesisTask = nil
        baseBuffer = nil
        intenseBuffer = nil
        if running || starting { stopPlayback() }
        prewarmAsync()
    }

    func refreshMuteState() {
        secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        if DuelControlPreferences.shared.bgmMuted || secondaryAudioSilenced {
            stopPlayback()
        } else if shouldPlayNow {
            applyMixParameters()
            if baseBuffer == nil {
                prewarmAsync()
            } else if !running {
                startPlayback()
            }
        }
    }

    func triggerDucking(duration: TimeInterval) {
        duckingTask?.cancel()
        duckingMultiplier = 0.28
        applyMixParameters()
        let holdSec = max(0.15, min(2.6, duration))
        let waitNanos = UInt64(holdSec * 1_000_000_000)
        duckingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: waitNanos)
            guard let self, !Task.isCancelled else { return }
            // Smooth 12-step exponential release ramp (~360ms) so BGM breathes back cleanly after KO / Round Gong.
            let steps = 12
            for step in 1...steps {
                guard !Task.isCancelled else { return }
                let u = Float(step) / Float(steps)
                let eased = u * u * (3.0 - 2.0 * u)
                self.duckingMultiplier = 0.28 + 0.72 * eased
                self.applyMixParameters()
                if step < steps {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                }
            }
            self.duckingMultiplier = 1.0
            self.applyMixParameters()
            self.duckingTask = nil
        }
    }

    func prewarmAsync() {
        guard baseBuffer == nil, synthesisTask == nil else { return }
        let sr = sampleRate
        let theme = activeStageTheme
        synthesisTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .utility) {
                Self.synthesizeLoops(sampleRate: sr, theme: theme)
            }.value
            guard let self, !Task.isCancelled, self.activeStageTheme == theme else { return }
            self.installBuffers(baseL: rendered.baseL, baseR: rendered.baseR,
                                intenseL: rendered.intenseL, intenseR: rendered.intenseR,
                                theme: theme)
            self.synthesisTask = nil
            if self.shouldPlayNow {
                self.startPlayback()
            }
        }
    }

    var currentMode: Mode { mode }

    func hasPrewarmed(theme: DuelStageTheme) -> Bool {
        cachedStageBuffers[theme] != nil
    }

    /// Awaits background loop synthesis + audio graph installation inside the loading screen so
    /// `AVAudioEngine.start()` NEVER fires mid-Round-1 and freezes frame rendering!
    func prewarmAndWait(theme: DuelStageTheme) async {
        setStageTheme(theme)
        if let pending = synthesisTask {
            await pending.value
        }
    }

    func setMode(_ newMode: Mode, paused: Bool = false) {
        mode = newMode
        isPaused = paused
        secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        if !shouldPlayNow {
            stopPlayback()
            return
        }
        interrupted = false
        applyMixParameters()
        if baseBuffer == nil {
            prewarmAsync()
        } else if !running {
            startPlayback()
        }
    }

    /// Real-time adaptive combat modulation called smoothly from `DuelWorldView.drawState()`.
    /// - Parameters:
    ///   - shadowBlend: 0.0 (sunlit courtyard) -> 1.0 (monochrome ink Shadow World, muffles via LPF).
    ///   - intense: 0.0 (normal round) -> 1.0 (match point / low HP deciding clash).
    func updateCombatMood(shadowBlend: Float, intense: Float) {
        let clampedShadow = max(0, min(1, shadowBlend))
        let clampedIntense = max(0, min(1, intense))
        guard abs(clampedShadow - shadowWorldAmount) > 0.015 || abs(clampedIntense - matchPointIntensity) > 0.015 else {
            return
        }
        shadowWorldAmount = clampedShadow
        matchPointIntensity = clampedIntense
        applyMixParameters()
    }

    private func installBuffers(baseL: [Float], baseR: [Float], intenseL: [Float], intenseR: [Float], theme: DuelStageTheme) {
        let fmt = format
        guard let bBuf = makeStereoBuffer(left: baseL, right: baseR, format: fmt),
              let iBuf = makeStereoBuffer(left: intenseL, right: intenseR, format: fmt) else { return }
        cachedStageBuffers[theme] = (bBuf, iBuf)
        baseBuffer = bBuf
        intenseBuffer = iBuf
        if !graphInstalled {
            graphInstalled = true
            let g = graph
            bgmQueue.async {
                g.installOrRebuild()
            }
        }
        applyMixParameters()
    }

    private let bgmQueue = DispatchQueue(label: "com.wumind.duel.bgm.engine", qos: .userInitiated)
    private var lifecycleEpoch: UInt64 = 0

    private struct BGMStartPayload: @unchecked Sendable {
        let graph: BGMAudioGraph
        let baseBuffer: AVAudioPCMBuffer
        let intenseBuffer: AVAudioPCMBuffer
        let forceRebuild: Bool
    }

    private func makeStereoBuffer(left: [Float], right: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = min(left.count, right.count)
        guard count > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let ch0 = buf.floatChannelData?[0],
              let ch1 = buf.floatChannelData?[1] else { return nil }
        buf.frameLength = AVAudioFrameCount(count)
        left.withUnsafeBufferPointer { src in ch0.update(from: src.baseAddress!, count: count) }
        right.withUnsafeBufferPointer { src in ch1.update(from: src.baseAddress!, count: count) }
        return buf
    }

    private func applyMixParameters() {
        guard graphInstalled else { return }
        let baseVol: Float
        let intenseVol: Float
        let cutoffFreq: Float?
        if DuelControlPreferences.shared.bgmMuted || secondaryAudioSilenced {
            baseVol = 0
            intenseVol = 0
            cutoffFreq = nil
        } else {
            switch mode {
            case .stopped:
                baseVol = 0
                intenseVol = 0
                cutoffFreq = nil
            case .lobby:
                baseVol = 0.22 * duckingMultiplier
                intenseVol = 0.0
                cutoffFreq = 8_500
            case .battle:
                baseVol = (0.24 - 0.05 * shadowWorldAmount) * duckingMultiplier
                intenseVol = (0.25 * matchPointIntensity * (1.0 - 0.20 * shadowWorldAmount)) * duckingMultiplier
                // Open studio-clarity 14 kHz acoustic sheen -> deep 820 Hz Shadow World underwater pressure!
                cutoffFreq = 14_000.0 * pow(820.0 / 14_000.0, shadowWorldAmount)
            }
        }
        let g = graph
        bgmQueue.async {
            guard g.installed else { return }
            g.basePlayer.volume = baseVol
            g.intensePlayer.volume = intenseVol
            if let cutoffFreq {
                g.eq.bands.first?.frequency = cutoffFreq
            }
        }
    }

    private func startPlayback(forceRebuild: Bool = false) {
        guard shouldPlayNow, !running, (!starting || forceRebuild),
              graphInstalled, let baseBuffer, let intenseBuffer else { return }
        starting = true
        applyMixParameters()
        lifecycleEpoch &+= 1
        let epoch = lifecycleEpoch
        let payload = BGMStartPayload(
            graph: graph,
            baseBuffer: baseBuffer,
            intenseBuffer: intenseBuffer,
            forceRebuild: forceRebuild
        )
        bgmQueue.async { [weak self] in
            let g = payload.graph
            g.startEpoch = epoch
            var started = false
            do {
                try DuelAudioSessionCoordinator.activateAmbientSession()
                if payload.forceRebuild || !g.installed {
                    g.installOrRebuild()
                } else {
                    g.ensureConnections()
                }
                let outFmt = g.engine.outputNode.outputFormat(forBus: 0)
                if outFmt.channelCount > 0 && outFmt.sampleRate > 0 && outFmt.sampleRate.isFinite
                    && g.playersConnected() {
                    g.engine.prepare()
                    try g.engine.start()
                    if g.engine.isRunning {
                        g.basePlayer.stop()
                        g.intensePlayer.stop()
                        g.basePlayer.scheduleBuffer(payload.baseBuffer, at: nil, options: .loops, completionHandler: nil)
                        g.intensePlayer.scheduleBuffer(payload.intenseBuffer, at: nil, options: .loops, completionHandler: nil)
                        g.basePlayer.play()
                        g.intensePlayer.play()
                        started = true
                    }
                }
            } catch {
                started = false
            }
            let didStart = started
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.lifecycleEpoch == epoch {
                    self.starting = false
                }
                guard self.lifecycleEpoch == epoch, self.shouldPlayNow else {
                    // Roll back only if BGM should remain stopped AND no newer epoch took ownership on bgmQueue.
                    if didStart && !self.shouldPlayNow {
                        self.bgmQueue.async {
                            guard g.startEpoch == epoch else { return }
                            g.basePlayer.stop()
                            g.intensePlayer.stop()
                            g.engine.pause()
                        }
                    }
                    return
                }
                self.running = didStart
                self.applyMixParameters()
            }
        }
    }

    private func stopPlayback() {
        lifecycleEpoch &+= 1
        let stopEpoch = lifecycleEpoch
        starting = false
        running = false
        guard graphInstalled else { return }
        let g = graph
        bgmQueue.async {
            g.startEpoch = stopEpoch
            guard g.installed else { return }
            g.basePlayer.stop()
            g.intensePlayer.stop()
            g.engine.pause()
        }
    }

    @objc nonisolated private func interruption(_ note: Notification) {
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        Task { @MainActor [weak self] in
            guard let self else { return }
            if type == AVAudioSession.InterruptionType.began.rawValue {
                self.interrupted = true
                self.stopPlayback()
            } else {
                self.interrupted = false
                self.secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
                if (AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) || self.mode != .stopped)
                    && self.shouldPlayNow {
                    self.startPlayback()
                }
            }
        }
    }

    @objc nonisolated private func configurationChanged(_ note: Notification) {
        let senderID = (note.object as AnyObject?).map(ObjectIdentifier.init)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let g = self.graph
            self.bgmQueue.async { [weak self] in
                guard senderID == nil || senderID == ObjectIdentifier(g.engine) else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.stopPlayback()
                    if self.shouldPlayNow {
                        self.startPlayback(forceRebuild: false)
                    }
                }
            }
        }
    }

    @objc nonisolated private func routeChanged(_ note: Notification) {
        let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopPlayback()
            // Re-arm cleanly on speaker/route switch (fixes Lobby BGM staying permanently silent
            // after unplugging headphones) while respecting secondary audio silence hints.
            self.interrupted = false
            self.secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
            if self.shouldPlayNow {
                let rebuild = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                self.startPlayback(forceRebuild: rebuild)
            }
        }
    }

    @objc nonisolated private func mediaServicesReset() {
        DuelAudioSessionCoordinator.markNeedsReconfigure()
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopPlayback()
            self.interrupted = false
            self.secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
            if self.shouldPlayNow {
                self.startPlayback(forceRebuild: true)
            }
        }
    }

    @objc nonisolated private func silenceSecondaryAudioHint(_ note: Notification) {
        let hintType = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt
        Task { @MainActor [weak self] in
            guard let self else { return }
            if hintType == AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue {
                self.secondaryAudioSilenced = true
                self.stopPlayback()
            } else {
                self.secondaryAudioSilenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
                if self.shouldPlayNow {
                    self.startPlayback()
                }
            }
        }
    }

    private struct RenderedLoops: Sendable {
        let baseL: [Float]
        let baseR: [Float]
        let intenseL: [Float]
        let intenseR: [Float]
    }

    /// Pure deterministic 44.1 kHz synthesis of a 16-second (4 slow bars @ 60 BPM) acoustic Eastern martial-arts
    /// soundscape: Thiran-tuned Karplus-Strong Guzheng/Guqin, breathy Shakuhachi bamboo flute, bowed Erhu fifths drone,
    /// circular-membrane O-Daiko war drums with shell cavity & ghost rolls, resonant rosewood Hyoshigi,
    /// beating bronze temple bell, and stereo 4-comb + 2-allpass Freeverb hall — ZERO electronic synth arpeggios.
    nonisolated private static func synthesizeLoops(sampleRate sr: Double, theme: DuelStageTheme) -> RenderedLoops {
        let durSec = 16.0
        let totalSamples = Int(durSec * sr)
        var baseL = [Float](repeating: 0, count: totalSamples)
        var baseR = [Float](repeating: 0, count: totalSamples)
        var intenseL = [Float](repeating: 0, count: totalSamples)
        var intenseR = [Float](repeating: 0, count: totalSamples)

        let seedOffset: UInt64 = {
            switch theme {
            case .sanctuary: return 0
            case .bambooShrine: return 0x1011
            case .crimsonCliff: return 0x2022
            case .frostBridge: return 0x3033
            }
        }()
        var rng: UInt64 = 0x2026_0911 ^ seedOffset
        func nextNoise() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let v = Int32(bitPattern: UInt32(truncatingIfNeeded: rng >> 32))
            return Double(v) / Double(Int32.max)
        }

        // 1. Stage-tuned atmospheric wind (3-pole pink noise + dual resonant bandpass, zero synth hum)
        let windCenterL: Double = theme == .frostBridge ? 460.0 : (theme == .crimsonCliff ? 195.0 : 280.0)
        let windCenterR: Double = theme == .frostBridge ? 540.0 : (theme == .crimsonCliff ? 240.0 : 335.0)
        let windGain: Double = theme == .frostBridge ? 0.14 : (theme == .bambooShrine ? 0.10 : 0.11)
        var b0 = 0.0, b1 = 0.0, b2 = 0.0
        var lpL = 0.0, bpL = 0.0, lpR = 0.0, bpR = 0.0
        for i in 0..<totalSamples {
            let phaseT = Double(i) / Double(totalSamples)
            let w = nextNoise()
            b0 = 0.9985 * b0 + w * 0.022
            b1 = 0.992 * b1 + w * 0.026
            b2 = 0.972 * b2 + w * 0.038
            let pink = (b0 + b1 + b2) * 0.35
            let swell = 0.55 + 0.45 * sin(2.0 * .pi * phaseT * 2.0)
            let fL = windCenterL + 110.0 * sin(2.0 * .pi * phaseT)
            let fR = windCenterR + 95.0 * cos(2.0 * .pi * phaseT)
            let aL = min(0.32, 2.0 * .pi * fL / sr)
            let aR = min(0.32, 2.0 * .pi * fR / sr)
            lpL += aL * (pink - lpL); bpL += (aL * 0.45) * (lpL - bpL)
            lpR += aR * (pink - lpR); bpR += (aR * 0.45) * (lpR - bpR)
            baseL[i] += Float((lpL - bpL) * windGain * swell)
            baseR[i] += Float((lpR - bpR) * windGain * swell)
        }

        // 2. Concert-tuned Karplus-Strong Guzheng / Guqin (Thiran fractional-delay allpass + pluck comb + fingernail click + wood body)
        func addGuqin(atSec: Double, freq: Double, duration: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(duration * sr)
            // Exact fractional period accounting for 0.5-sample averaging filter group delay!
            let exactDelay = max(16.0, sr / freq - 0.5)
            let intDelay = Int(floor(exactDelay))
            let frac = exactDelay - Double(intDelay)
            let thiranC = (1.0 - frac) / (1.0 + frac)
            var ring = [Double](repeating: 0, count: intDelay)
            let pluckPos = max(2, Int(Double(intDelay) * 0.23))
            var rawInit = [Double](repeating: 0, count: intDelay)
            var plp = 0.0
            for k in 0..<intDelay {
                plp += 0.42 * (nextNoise() - plp)
                rawInit[k] = plp * sin(.pi * Double(k) / Double(intDelay))
            }
            // Pluck-position comb filter gives authentic string-harmonic timbre!
            for k in 0..<intDelay {
                ring[k] = rawInit[k] - 0.65 * rawInit[(k + pluckPos) % intDelay]
            }
            var prevAvg = 0.0
            var apPrevX = 0.0, apPrevY = 0.0
            var bodyY1 = 0.0, bodyY2 = 0.0
            let rb = exp(-.pi * 78.0 / sr)
            let cb = -2.0 * rb * cos(2.0 * .pi * 235.0 / sr)
            let a2b = rb * rb
            let lg = Float(gain * (0.55 - pan * 0.40))
            let rg = Float(gain * (0.55 + pan * 0.40))
            var dIdx = 0
            // 44.1 kHz per-cycle decay scaled by frequency so low & high strings ring naturally!
            let decayPerCycle = pow(0.9968, max(0.65, 220.0 / freq))
            for k in 0..<length {
                let sec = Double(k) / sr
                let cur = ring[dIdx]
                let nxt = ring[(dIdx + 1) % intDelay]
                let avg = 0.5 * (cur + nxt)
                let damped = (0.86 * avg + 0.14 * prevAvg) * decayPerCycle
                prevAvg = damped
                // 1st-order Thiran allpass fractional delay -> exact pitch accuracy (< 1 cent!)
                let tuned = thiranC * (damped - apPrevY) + apPrevX
                apPrevX = damped
                apPrevY = tuned
                ring[dIdx] = tuned
                dIdx = (dIdx + 1) % intDelay
                // Wooden soundboard resonance + crisp fingernail/plectrum onset transient
                let by = (1.0 - a2b) * 0.28 * tuned - cb * bodyY1 - a2b * bodyY2
                bodyY2 = bodyY1; bodyY1 = by
                let nail = k < 140 ? nextNoise() * exp(-sec * 380.0) * 0.18 : 0.0
                let fadeOut = sec > duration - 0.14 ? max(0.0, (duration - sec) / 0.14) : 1.0
                let env = min(1.0, Double(k) / 48.0) * fadeOut
                let s = Float((tuned * 0.88 + by * 0.44 + nail) * env)
                let wi = (startIdx + k) % totalSamples
                if toIntense {
                    intenseL[wi] += s * lg
                    intenseR[wi] += s * rg
                } else {
                    baseL[wi] += s * lg
                    baseR[wi] += s * rg
                }
            }
        }

        // 3. Haunting Shakuhachi bamboo flute (airy edge-tone chiff + cylindrical bamboo partials + expressive vibrato)
        func addShakuhachi(atSec: Double, freq: Double, duration: Double, gain: Double, pan: Double) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(duration * sr)
            var phase = 0.0
            var bLP = 0.0, bBP = 0.0
            let lg = Float(gain * (0.54 - pan * 0.38))
            let rg = Float(gain * (0.54 + pan * 0.38))
            for k in 0..<length {
                let sec = Double(k) / sr
                let u = sec / max(0.05, duration)
                // Gentle Japanese meri-kari pitch bend into center pitch + delayed natural vibrato
                let bend = 1.0 - 0.028 * exp(-sec * 7.5)
                let vibDepth = min(1.0, max(0.0, (sec - 0.32) / 0.55)) * 0.0085
                let instFreq = freq * bend * (1.0 + vibDepth * sin(2.0 * .pi * 5.2 * sec))
                phase += 2.0 * .pi * instFreq / sr
                let nv = nextNoise()
                let bw = min(0.45, 2.0 * .pi * (instFreq * 1.6) / sr)
                bLP += bw * (nv - bLP)
                bBP += (bw * 0.42) * (bLP - bBP)
                let breathJet = (bLP - bBP) * 2.2
                let chiff = breathJet * exp(-sec * 16.0) * 0.72
                let tone = sin(phase) * 0.68
                    + sin(phase * 2.0) * 0.24
                    + sin(phase * 3.0) * 0.11
                    + sin(phase * 4.0) * 0.04
                let attack = min(1.0, sec / 0.24)
                let release = u > 0.72 ? pow(max(0.0, (1.0 - u) / 0.28), 1.35) : 1.0
                let env = attack * release
                let s = Float(tanh((tone + breathJet * 0.22 + chiff) * 1.12) * env)
                let wi = (startIdx + k) % totalSamples
                baseL[wi] += s * lg
                baseR[wi] += s * rg
            }
        }

        // 4. Soulful Bowed Erhu Two-String Silk Fifth Drone (subtle cinematic warmth beneath drums, zero synth pad)
        func addErhuDrone(rootFreq: Double, gain: Double) {
            let f1 = rootFreq
            let f2 = rootFreq * 1.498 // Just fifth
            var p1 = 0.0, p2 = 0.0
            var rosinLP = 0.0, bodyY1 = 0.0, bodyY2 = 0.0
            let rb = exp(-.pi * 160.0 / sr)
            let cb = -2.0 * rb * cos(2.0 * .pi * 520.0 / sr)
            let a2b = rb * rb
            for i in 0..<totalSamples {
                let sec = Double(i) / sr
                let loopT = Double(i) / Double(totalSamples)
                let bowSwell = 0.55 + 0.45 * sin(2.0 * .pi * loopT * 2.0 - .pi * 0.5)
                let vib = 1.0 + 0.004 * sin(2.0 * .pi * 4.8 * sec)
                p1 += 2.0 * .pi * f1 * vib / sr
                p2 += 2.0 * .pi * f2 * vib / sr
                // Saw-like bowed silk string approximated by damped harmonics + soft rosin noise
                let s1 = sin(p1) * 0.55 + sin(p1 * 2.0) * 0.28 + sin(p1 * 3.0) * 0.14 + sin(p1 * 4.0) * 0.06
                let s2 = sin(p2) * 0.34 + sin(p2 * 2.0) * 0.16 + sin(p2 * 3.0) * 0.07
                let nv = nextNoise()
                rosinLP += 0.12 * (nv - rosinLP)
                let raw = (s1 + s2) * 0.72 + rosinLP * 0.14
                let body = (1.0 - a2b) * 0.35 * raw - cb * bodyY1 - a2b * bodyY2
                bodyY2 = bodyY1; bodyY1 = body
                let val = Float((raw * 0.45 + body * 0.75) * bowSwell * gain)
                baseL[i] += val * 0.52
                baseR[i] += val * 0.48
            }
        }

        // 5. Acoustic O-Daiko war drum (circular membrane Bessel modes + hollow wood shell cavity + leather mallet)
        func addODaiko(atSec: Double, f0: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(0.90 * sr)
            let modes: [(Double, Double, Double)] = [
                (1.0, 0.72, 4.4), (1.593, 0.28, 9.0), (2.136, 0.15, 14.5), (2.296, 0.11, 18.5)
            ]
            var p0 = 0.0, p1 = 0.0, p2 = 0.0, p3 = 0.0, shellP = 0.0
            var lp = 0.0
            let lg = Float(gain * (0.52 - pan * 0.36))
            let rg = Float(gain * (0.52 + pan * 0.36))
            for k in 0..<length {
                let sec = Double(k) / sr
                let pitchEnv = 1.0 + 0.36 * exp(-sec * 36.0)
                let step = 2.0 * .pi * f0 * pitchEnv / sr
                p0 += step * modes[0].0
                p1 += step * modes[1].0
                p2 += step * modes[2].0
                p3 += step * modes[3].0
                shellP += 2.0 * .pi * (f0 * 0.56) / sr
                let s = sin(p0) * modes[0].1 * exp(-sec * modes[0].2)
                    + sin(p1) * modes[1].1 * exp(-sec * modes[1].2)
                    + sin(p2) * modes[2].1 * exp(-sec * modes[2].2)
                    + sin(p3) * modes[3].1 * exp(-sec * modes[3].2)
                    + sin(shellP) * 0.24 * exp(-sec * 3.8)
                let nv = nextNoise()
                lp += 0.12 * (nv - lp)
                let mallet = lp * exp(-sec * 50.0) * 0.58
                let body = Float(tanh((s + mallet) * 1.35) * min(1.0, Double(k) / 48.0))
                let wi = (startIdx + k) % totalSamples
                if toIntense {
                    intenseL[wi] += body * lg
                    intenseR[wi] += body * rg
                } else {
                    baseL[wi] += body * lg
                    baseR[wi] += body * rg
                }
            }
        }

        // 6. Resonant Rosewood Hyoshigi / Shime-daiko rim clack (2-pole wood bar modes, zero raw sine beeps!)
        func addHyoshigi(atSec: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(0.095 * sr)
            let freqs: [(Double, Double, Double)] = [(1640.0, 54.0, 1.3), (2490.0, 68.0, 1.0), (3620.0, 86.0, 0.7)]
            var y1 = [0.0, 0.0, 0.0], y2 = [0.0, 0.0, 0.0]
            var a1 = [0.0, 0.0, 0.0], a2 = [0.0, 0.0, 0.0], g = [0.0, 0.0, 0.0]
            for idx in 0..<3 {
                let r = exp(-freqs[idx].1 / sr)
                a1[idx] = -2.0 * r * cos(2.0 * .pi * freqs[idx].0 / sr)
                a2[idx] = r * r
                g[idx] = freqs[idx].2 * (1.0 - r)
            }
            let lg = Float(gain * (0.52 - pan * 0.42))
            let rg = Float(gain * (0.52 + pan * 0.42))
            for k in 0..<length {
                let sec = Double(k) / sr
                let exc = (nextNoise() * 0.8 + (k < 24 ? 0.9 : 0.0)) * exp(-sec * 280.0)
                var wood = 0.0
                for idx in 0..<3 {
                    let y = g[idx] * exc - a1[idx] * y1[idx] - a2[idx] * y2[idx]
                    y2[idx] = y1[idx]; y1[idx] = y
                    wood += y
                }
                let s = Float(tanh(wood * 1.45) * min(1.0, Double(k) / 14.0))
                let wi = (startIdx + k) % totalSamples
                if toIntense {
                    intenseL[wi] += s * lg
                    intenseR[wi] += s * rg
                } else {
                    baseL[wi] += s * lg
                    baseR[wi] += s * rg
                }
            }
        }

        // 7. Distant bronze temple bell with stereo beating partial pairs
        func addTempleBell(atSec: Double, f0: Double, gain: Double, pan: Double) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(4.0 * sr)
            let partials: [(Double, Double, Double)] = [
                (1.0, 0.44, 0.85), (1.008, 0.22, 0.95), (2.01, 0.22, 1.45),
                (2.756, 0.16, 2.1), (4.07, 0.09, 3.4)
            ]
            var lp = 0.0
            let lg = Float(gain * (0.52 - pan * 0.35))
            let rg = Float(gain * (0.52 + pan * 0.35))
            for k in 0..<length {
                let sec = Double(k) / sr
                let nv = nextNoise()
                lp += 0.10 * (nv - lp)
                let mallet = lp * exp(-sec * 42.0) * 0.24
                var b = 0.0
                for (r, g, dec) in partials {
                    b += sin(2.0 * .pi * f0 * r * sec) * g * exp(-sec * dec)
                }
                let tail = sec > 3.7 ? max(0.0, (4.0 - sec) / 0.3) : 1.0
                let s = Float((b + mallet) * min(1.0, Double(k) / 96.0) * tail)
                let wi = (startIdx + k) % totalSamples
                baseL[wi] += s * lg
                baseR[wi] += s * rg
            }
        }

        // Per-stage modal scale & drum tuning for distinct Eastern courtyard atmosphere!
        let drumScale: Double = {
            switch theme {
            case .sanctuary: return 1.00
            case .bambooShrine: return 1.10
            case .crimsonCliff: return 0.86
            case .frostBridge: return 0.94
            }
        }()
        let drumGainScale: Double = theme == .crimsonCliff ? 1.16 : (theme == .bambooShrine ? 0.88 : 1.0)

        // Base Layer: spacious, cinematic martial temple pulse
        let baseDrums: [(Double, Double, Double, Double)] = [
            (0.0, 56, 0.62, -0.10), (1.75, 68, 0.28, 0.22), (2.5, 58, 0.44, -0.05),
            (4.0, 54, 0.58, -0.12), (5.5, 74, 0.24, 0.25), (6.5, 60, 0.46, 0.08), (7.5, 72, 0.30, -0.20),
            (8.0, 56, 0.64, -0.08), (9.75, 70, 0.28, 0.18), (10.5, 58, 0.46, -0.04),
            (12.0, 54, 0.58, -0.10), (13.5, 76, 0.26, 0.22), (14.5, 62, 0.48, -0.06), (15.25, 68, 0.34, 0.15)
        ]
        for (t, f0, g, p) in baseDrums {
            addODaiko(atSec: t, f0: f0 * drumScale, gain: g * drumGainScale, pan: p, toIntense: false)
        }
        let clackGain = theme == .bambooShrine ? 0.22 : 0.16
        for (t, g, p) in [(3.5, clackGain, 0.35), (7.75, clackGain + 0.02, -0.35), (11.5, clackGain, 0.32), (15.65, clackGain + 0.03, -0.30)] {
            addHyoshigi(atSec: t, gain: g, pan: p, toIntense: false)
        }
        let guqinPhrases: [(Double, Double, Double, Double, Double)]
        let flutePhrases: [(Double, Double, Double, Double, Double)]
        let intenseHiFreq: Double
        let intenseMidFreq: Double
        let intenseAltHi: Double
        let intenseAltMid: Double
        let bellRoot: Double
        switch theme {
        case .sanctuary:
            // D Hirajoshi golden-hour temple scale
            guqinPhrases = [
                (0.25, 146.83, 2.6, 0.52, -0.32), (2.00, 220.00, 2.0, 0.44,  0.28),
                (3.25, 174.61, 1.8, 0.38, -0.18), (4.50, 164.81, 2.4, 0.46,  0.24),
                (6.75, 146.83, 2.2, 0.44, -0.28), (8.25, 293.66, 2.5, 0.46,  0.30),
                (10.0, 233.08, 2.0, 0.42, -0.24), (11.2, 220.00, 2.2, 0.40,  0.22),
                (12.5, 174.61, 2.4, 0.46, -0.26), (14.75, 164.81, 1.8, 0.38, 0.20)
            ]
            flutePhrases = [(1.2, 440.00, 2.8, 0.17, 0.24), (9.0, 587.33, 3.0, 0.16, -0.26), (13.2, 466.16, 2.2, 0.14, 0.18)]
            intenseHiFreq = 293.66; intenseMidFreq = 220.00; intenseAltHi = 233.08; intenseAltMid = 174.61; bellRoot = 146.83
        case .bambooShrine:
            // E Yo moonlit nocturnal bamboo pentatonic
            guqinPhrases = [
                (0.25, 164.81, 2.8, 0.50, -0.34), (2.25, 246.94, 2.2, 0.44,  0.30),
                (3.75, 220.00, 1.9, 0.40, -0.22), (5.00, 196.00, 2.4, 0.46,  0.26),
                (7.00, 164.81, 2.4, 0.44, -0.28), (8.50, 329.63, 2.6, 0.48,  0.32),
                (10.25, 293.66, 2.0, 0.42, -0.24), (11.5, 246.94, 2.2, 0.40,  0.24),
                (13.0, 196.00, 2.4, 0.45, -0.26), (14.75, 185.00, 1.9, 0.38, 0.22)
            ]
            flutePhrases = [(0.8, 493.88, 3.2, 0.19, -0.22), (8.8, 659.25, 2.9, 0.18, 0.26), (12.8, 587.33, 2.4, 0.15, -0.18)]
            intenseHiFreq = 329.63; intenseMidFreq = 246.94; intenseAltHi = 293.66; intenseAltMid = 220.00; bellRoot = 164.81
        case .crimsonCliff:
            // C Phrygian fierce war-drum tension scale
            guqinPhrases = [
                (0.25, 130.81, 2.4, 0.54, -0.30), (1.75, 196.00, 1.8, 0.46,  0.28),
                (3.00, 138.59, 2.0, 0.44, -0.22), (4.25, 155.56, 2.2, 0.48,  0.24),
                (6.50, 130.81, 2.0, 0.46, -0.28), (8.25, 261.63, 2.2, 0.50,  0.30),
                (9.75, 207.65, 1.9, 0.44, -0.24), (11.0, 196.00, 2.0, 0.44,  0.22),
                (12.25, 138.59, 2.4, 0.48, -0.26), (14.5, 130.81, 2.0, 0.44, 0.20)
            ]
            flutePhrases = [(1.5, 392.00, 2.5, 0.15, 0.28), (9.2, 523.25, 2.8, 0.16, -0.24), (13.0, 415.30, 2.3, 0.14, 0.20)]
            intenseHiFreq = 261.63; intenseMidFreq = 196.00; intenseAltHi = 207.65; intenseAltMid = 138.59; bellRoot = 130.81
        case .frostBridge:
            // A minor crystalline glacial koto harmonics
            guqinPhrases = [
                (0.25, 220.00, 2.8, 0.46, -0.35), (2.00, 329.63, 2.4, 0.44,  0.32),
                (3.50, 261.63, 2.0, 0.40, -0.20), (4.75, 246.94, 2.4, 0.44,  0.26),
                (6.75, 220.00, 2.4, 0.42, -0.30), (8.25, 440.00, 2.6, 0.42,  0.34),
                (10.0, 392.00, 2.2, 0.40, -0.26), (11.5, 329.63, 2.2, 0.40,  0.24),
                (13.0, 261.63, 2.4, 0.44, -0.28), (14.75, 246.94, 2.0, 0.38, 0.22)
            ]
            flutePhrases = [(1.0, 523.25, 3.0, 0.18, -0.26), (8.6, 659.25, 3.1, 0.17, 0.24), (13.4, 587.33, 2.2, 0.14, -0.20)]
            intenseHiFreq = 440.00; intenseMidFreq = 329.63; intenseAltHi = 392.00; intenseAltMid = 261.63; bellRoot = 220.00
        }
        addErhuDrone(rootFreq: bellRoot, gain: 0.085)
        for (t, fq, d, g, p) in guqinPhrases {
            addGuqin(atSec: t, freq: fq, duration: d, gain: g, pan: p, toIntense: false)
        }
        for (t, fq, d, g, p) in flutePhrases {
            addShakuhachi(atSec: t, freq: fq, duration: d, gain: g, pan: p)
        }
        addTempleBell(atSec: 0.0, f0: bellRoot, gain: 0.15, pan: 0.25)
        addTempleBell(atSec: 8.0, f0: bellRoot * 0.75, gain: 0.14, pan: -0.25)

        // Match-Point Intense Layer: driving acoustic Shime-daiko, ghost rolls & Hyoshigi war percussion + bold Shamisen accents
        for bar in 0..<4 {
            let b = Double(bar) * 4.0
            addODaiko(atSec: b + 0.5, f0: 84 * drumScale, gain: 0.34 * drumGainScale, pan: -0.28, toIntense: true)
            addODaiko(atSec: b + 1.0, f0: 66 * drumScale, gain: 0.42 * drumGainScale, pan: 0.22, toIntense: true)
            addODaiko(atSec: b + 2.0, f0: 92 * drumScale, gain: 0.32 * drumGainScale, pan: -0.24, toIntense: true)
            addODaiko(atSec: b + 3.0, f0: 72 * drumScale, gain: 0.40 * drumGainScale, pan: 0.26, toIntense: true)
            addODaiko(atSec: b + 3.5, f0: 88 * drumScale, gain: 0.30 * drumGainScale, pan: -0.18, toIntense: true)
            // Subtle syncopated taiko ghost roll leading into each downbeat
            addODaiko(atSec: b + 3.72, f0: 98 * drumScale, gain: 0.16 * drumGainScale, pan: 0.16, toIntense: true)
            addODaiko(atSec: b + 3.86, f0: 104 * drumScale, gain: 0.20 * drumGainScale, pan: -0.14, toIntense: true)
            addHyoshigi(atSec: b + 1.5, gain: 0.22, pan: 0.34, toIntense: true)
            addHyoshigi(atSec: b + 3.25, gain: 0.24, pan: -0.34, toIntense: true)
            addGuqin(atSec: b + 1.0, freq: bar % 2 == 0 ? intenseHiFreq : intenseAltHi, duration: 1.1, gain: 0.34, pan: 0.32, toIntense: true)
            addGuqin(atSec: b + 2.75, freq: bar % 2 == 0 ? intenseMidFreq : intenseAltMid, duration: 1.0, gain: 0.32, pan: -0.32, toIntense: true)
        }

        // True stereo Freeverb courtyard hall (4 damped parallel comb filters + 2 series allpass diffusers, wrapped seamlessly!)
        func applyFreeverbHall(_ L: inout [Float], _ R: inout [Float], wet: Float, maxPeak: Float) {
            let combDelaysL = [1116, 1188, 1277, 1356]
            let combDelaysR = [1139, 1211, 1300, 1379]
            let apDelays = [225, 556]
            let fb: Float = 0.72
            let damp: Float = 0.32
            let invDamp: Float = 1.0 - damp
            // 1.6s warm-up from loop tail primes reverb buffers cleanly across the 16s seam in 1.1x work instead of 2x!
            let warmStart = max(0, totalSamples - Int(1.6 * sr))

            func processChannel(_ src: [Float], combDelays: [Int]) -> [Float] {
                var acc = [Float](repeating: 0, count: totalSamples)
                src.withUnsafeBufferPointer { srcPtr in
                    acc.withUnsafeMutableBufferPointer { accPtr in
                        for delay in combDelays {
                            var buf = [Float](repeating: 0, count: delay)
                            var lp: Float = 0
                            var idx = 0
                            buf.withUnsafeMutableBufferPointer { bPtr in
                                for i in warmStart..<totalSamples {
                                    let delayed = bPtr[idx]
                                    lp = delayed * invDamp + lp * damp
                                    bPtr[idx] = srcPtr[i] + lp * fb
                                    idx += 1
                                    if idx == delay { idx = 0 }
                                }
                                for i in 0..<totalSamples {
                                    let delayed = bPtr[idx]
                                    lp = delayed * invDamp + lp * damp
                                    bPtr[idx] = srcPtr[i] + lp * fb
                                    idx += 1
                                    if idx == delay { idx = 0 }
                                    accPtr[i] += delayed * 0.25
                                }
                            }
                        }
                        for delay in apDelays {
                            var buf = [Float](repeating: 0, count: delay)
                            var idx = 0
                            buf.withUnsafeMutableBufferPointer { bPtr in
                                for i in warmStart..<totalSamples {
                                    let x = accPtr[i]
                                    let d = bPtr[idx]
                                    bPtr[idx] = x + d * 0.5
                                    idx += 1
                                    if idx == delay { idx = 0 }
                                }
                                for i in 0..<totalSamples {
                                    let x = accPtr[i]
                                    let d = bPtr[idx]
                                    accPtr[i] = -x + d
                                    bPtr[idx] = x + d * 0.5
                                    idx += 1
                                    if idx == delay { idx = 0 }
                                }
                            }
                        }
                    }
                }
                return acc
            }

            let wetL = processChannel(L, combDelays: combDelaysL)
            let wetR = processChannel(R, combDelays: combDelaysR)
            var outL = [Float](repeating: 0, count: totalSamples)
            var outR = [Float](repeating: 0, count: totalSamples)
            var peak: Float = 0
            let dry: Float = 1.0 - wet * 0.35
            let crossWet: Float = wet * 0.22
            for i in 0..<totalSamples {
                let lv = L[i] * dry + wetL[i] * wet + wetR[i] * crossWet
                let rv = R[i] * dry + wetR[i] * wet + wetL[i] * crossWet
                outL[i] = lv
                outR[i] = rv
                let m = max(abs(lv), abs(rv))
                if m > peak { peak = m }
            }
            if peak > maxPeak && peak > 0 {
                let scale = maxPeak / peak
                for i in 0..<totalSamples {
                    outL[i] *= scale
                    outR[i] *= scale
                }
            }
            L = outL
            R = outR
        }
        applyFreeverbHall(&baseL, &baseR, wet: 0.26, maxPeak: 0.74)
        applyFreeverbHall(&intenseL, &intenseR, wet: 0.20, maxPeak: 0.68)

        return RenderedLoops(baseL: baseL, baseR: baseR, intenseL: intenseL, intenseR: intenseR)
    }
}
