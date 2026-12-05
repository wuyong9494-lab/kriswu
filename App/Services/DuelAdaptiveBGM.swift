import AVFoundation
import Foundation

/// 100% original procedural adaptive Eastern martial-arts BGM engine for Shadow Arena.
/// Synthesizes two seamlessly looping stereo PCM layers off the main thread (Base Temple Taiko +
/// Guzheng pentatonic ostinato + Shakuhachi breath motif, and a Match-Point Intense Percussion layer)
/// routed through a real-time `AVAudioUnitEQ` low-pass filter that muffles smoothly inside Shadow World.
@MainActor
final class DuelAdaptiveBGM: NSObject {
    static let shared = DuelAdaptiveBGM()

    enum Mode: Equatable {
        case stopped
        case lobby
        case battle
    }

    private let engine = AVAudioEngine()
    private let basePlayer = AVAudioPlayerNode()
    private let intensePlayer = AVAudioPlayerNode()
    private let mixNode = AVAudioMixerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 1)
    private let sampleRate: Double = 22_050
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
    private var running = false
    private var shadowWorldAmount: Float = 0
    private var matchPointIntensity: Float = 0

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interruption(_:)),
                           name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(configurationChanged),
                           name: .AVAudioEngineConfigurationChange, object: engine)
        center.addObserver(self, selector: #selector(routeChanged(_:)),
                           name: AVAudioSession.routeChangeNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    func setStageTheme(_ theme: DuelStageTheme) {
        guard theme != activeStageTheme || baseBuffer == nil else { return }
        activeStageTheme = theme
        if let cached = cachedStageBuffers[theme] {
            let wasRunning = running
            if wasRunning { stopPlayback() }
            baseBuffer = cached.base
            intenseBuffer = cached.intense
            if mode != .stopped && !isPaused && !interrupted {
                startPlayback()
            }
            return
        }
        synthesisTask?.cancel()
        synthesisTask = nil
        baseBuffer = nil
        intenseBuffer = nil
        if running { stopPlayback() }
        prewarmAsync()
    }

    func triggerDucking(duration: TimeInterval) {
        duckingTask?.cancel()
        duckingMultiplier = 0.30
        applyMixParameters()
        let waitNanos = UInt64(max(0.15, min(3.0, duration)) * 1_000_000_000)
        duckingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: waitNanos)
            guard let self, !Task.isCancelled else { return }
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
            if self.mode != .stopped && !self.isPaused && !self.interrupted {
                self.startPlayback()
            }
        }
    }

    func setMode(_ newMode: Mode, paused: Bool = false) {
        mode = newMode
        isPaused = paused
        if newMode == .stopped || paused {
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
        guard !graphInstalled else {
            applyMixParameters()
            return
        }
        graphInstalled = true

        engine.attach(basePlayer)
        engine.attach(intensePlayer)
        engine.attach(mixNode)
        engine.attach(eq)

        if let band = eq.bands.first {
            band.filterType = .lowPass
            band.frequency = 18_000
            band.bandwidth = 0.8
            band.bypass = false
        }

        // Route both layers into a dedicated AVAudioMixerNode first because AVAudioUnitEQ
        // only exposes a single input bus (bus 0); connecting two players directly to `eq`
        // would disconnect the first player and throw NSInternalInconsistencyException on play().
        engine.connect(basePlayer, to: mixNode, format: fmt)
        engine.connect(intensePlayer, to: mixNode, format: fmt)
        engine.connect(mixNode, to: eq, format: fmt)
        engine.connect(eq, to: engine.mainMixerNode, format: fmt)
        engine.prepare()
        applyMixParameters()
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
        switch mode {
        case .stopped:
            basePlayer.volume = 0
            intensePlayer.volume = 0
        case .lobby:
            basePlayer.volume = 0.16 * duckingMultiplier
            intensePlayer.volume = 0.0
            eq.bands.first?.frequency = 2_800
        case .battle:
            basePlayer.volume = (0.20 - 0.05 * shadowWorldAmount) * duckingMultiplier
            intensePlayer.volume = (0.22 * matchPointIntensity * (1.0 - 0.25 * shadowWorldAmount)) * duckingMultiplier
            // Warm cinematic low-pass sweep: 4.2kHz rich Guqin/O-Daiko -> 760Hz deep Shadow World pulse
            let cutoff: Float = 4_200.0 * pow(760.0 / 4_200.0, shadowWorldAmount)
            eq.bands.first?.frequency = cutoff
        }
    }

    private func startPlayback() {
        guard mode != .stopped, !isPaused, !interrupted, !running,
              graphInstalled, let baseBuffer, let intenseBuffer,
              !engine.outputConnectionPoints(for: basePlayer, outputBus: 0).isEmpty,
              !engine.outputConnectionPoints(for: intensePlayer, outputBus: 0).isEmpty else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default)
            try session.setActive(true)
            guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0 else {
                running = false
                return
            }
            applyMixParameters()
            engine.prepare()
            try engine.start()
            guard engine.isRunning else {
                running = false
                return
            }
            basePlayer.stop()
            intensePlayer.stop()
            basePlayer.scheduleBuffer(baseBuffer, at: nil, options: .loops, completionHandler: nil)
            intensePlayer.scheduleBuffer(intenseBuffer, at: nil, options: .loops, completionHandler: nil)
            basePlayer.play()
            intensePlayer.play()
            running = true
        } catch {
            running = false
        }
    }

    private func stopPlayback() {
        if graphInstalled {
            basePlayer.stop()
            intensePlayer.stop()
            engine.pause()
        }
        running = false
    }

    @objc nonisolated private func interruption(_ note: Notification) {
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        Task { @MainActor [weak self] in
            guard let self else { return }
            if type == AVAudioSession.InterruptionType.began.rawValue {
                self.interrupted = true
                self.stopPlayback()
            } else if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                self.interrupted = false
                if self.mode != .stopped && !self.isPaused {
                    self.startPlayback()
                }
            }
        }
    }

    @objc nonisolated private func configurationChanged() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopPlayback()
            if self.mode != .stopped && !self.isPaused && !self.interrupted {
                self.startPlayback()
            }
        }
    }

    @objc nonisolated private func routeChanged(_ note: Notification) {
        let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopPlayback()
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                self.interrupted = true
            } else if self.mode != .stopped && !self.isPaused {
                self.startPlayback()
            }
        }
    }

    private struct RenderedLoops: Sendable {
        let baseL: [Float]
        let baseR: [Float]
        let intenseL: [Float]
        let intenseR: [Float]
    }

    /// Pure deterministic synthesis of a 16-second (4 slow bars @ 60 BPM) acoustic Eastern martial-arts
    /// soundscape: autumn mountain wind, physical-modeling Karplus-Strong plucked Guqin/Koto with wood
    /// body resonance, circular-membrane multi-modal O-Daiko war drums, dry Hyoshigi wooden clappers,
    /// and sparse bronze temple bell — ZERO electronic synth oscillators or robotic arpeggios.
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
        let windCenterL: Double = theme == .frostBridge ? 420.0 : (theme == .crimsonCliff ? 185.0 : 260.0)
        let windCenterR: Double = theme == .frostBridge ? 490.0 : (theme == .crimsonCliff ? 225.0 : 310.0)
        let windGain: Double = theme == .frostBridge ? 0.17 : (theme == .bambooShrine ? 0.12 : 0.14)
        var b0 = 0.0, b1 = 0.0, b2 = 0.0
        var lpL = 0.0, bpL = 0.0, lpR = 0.0, bpR = 0.0
        for i in 0..<totalSamples {
            let phaseT = Double(i) / Double(totalSamples)
            let w = nextNoise()
            b0 = 0.997 * b0 + w * 0.029
            b1 = 0.985 * b1 + w * 0.032
            b2 = 0.950 * b2 + w * 0.048
            let pink = (b0 + b1 + b2) * 0.35
            let swell = 0.55 + 0.45 * sin(2.0 * .pi * phaseT * 2.0)
            let fL = windCenterL + 110.0 * sin(2.0 * .pi * phaseT)
            let fR = windCenterR + 95.0 * cos(2.0 * .pi * phaseT)
            let aL = min(0.35, 2.0 * .pi * fL / sr)
            let aR = min(0.35, 2.0 * .pi * fR / sr)
            lpL += aL * (pink - lpL); bpL += (aL * 0.45) * (lpL - bpL)
            lpR += aR * (pink - lpR); bpR += (aR * 0.45) * (lpR - bpR)
            baseL[i] += Float((lpL - bpL) * windGain * swell)
            baseR[i] += Float((lpR - bpR) * windGain * swell)
        }

        // 2. Physical-modeling Karplus-Strong Guqin / Koto silk string + wooden soundbox resonance
        func addGuqin(atSec: Double, freq: Double, duration: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(duration * sr)
            let pLen = max(12, Int((sr / freq).rounded()))
            var ring = [Double](repeating: 0, count: pLen)
            var plp = 0.0
            for k in 0..<pLen {
                plp += 0.32 * (nextNoise() - plp)
                ring[k] = plp * sin(.pi * Double(k) / Double(pLen))
            }
            var prevS = 0.0
            var bodyY1 = 0.0, bodyY2 = 0.0
            let rb = exp(-.pi * 85.0 / sr)
            let cb = -2.0 * rb * cos(2.0 * .pi * 215.0 / sr)
            let a2b = rb * rb
            let lg = Float(gain * (0.55 - pan * 0.40))
            let rg = Float(gain * (0.55 + pan * 0.40))
            var dIdx = 0
            for k in 0..<length {
                let sec = Double(k) / sr
                let cur = ring[dIdx]
                let nxt = ring[(dIdx + 1) % pLen]
                let avg = 0.5 * (cur + nxt)
                let filt = (0.78 * avg + 0.22 * prevS) * 0.9945
                prevS = filt
                ring[dIdx] = filt
                dIdx = (dIdx + 1) % pLen
                let by = (1.0 - a2b) * 0.25 * filt - cb * bodyY1 - a2b * bodyY2
                bodyY2 = bodyY1; bodyY1 = by
                let fadeOut = sec > duration - 0.12 ? max(0.0, (duration - sec) / 0.12) : 1.0
                let env = min(1.0, Double(k) / 55.0) * fadeOut
                let s = Float((filt * 0.85 + by * 0.45) * env)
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

        // 3. Acoustic O-Daiko war drum (circular membrane Bessel modes 1.0, 1.593, 2.136, 2.296 + leather mallet)
        func addODaiko(atSec: Double, f0: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(0.85 * sr)
            let modes: [(Double, Double, Double)] = [
                (1.0, 0.72, 4.8), (1.593, 0.28, 9.5), (2.136, 0.14, 15.0), (2.296, 0.10, 19.0)
            ]
            var p0 = 0.0, p1 = 0.0, p2 = 0.0, p3 = 0.0
            var lp = 0.0
            let lg = Float(gain * (0.52 - pan * 0.36))
            let rg = Float(gain * (0.52 + pan * 0.36))
            for k in 0..<length {
                let sec = Double(k) / sr
                let pitchEnv = 1.0 + 0.34 * exp(-sec * 36.0)
                let step = 2.0 * .pi * f0 * pitchEnv / sr
                p0 += step * modes[0].0
                p1 += step * modes[1].0
                p2 += step * modes[2].0
                p3 += step * modes[3].0
                let s = sin(p0) * modes[0].1 * exp(-sec * modes[0].2)
                    + sin(p1) * modes[1].1 * exp(-sec * modes[1].2)
                    + sin(p2) * modes[2].1 * exp(-sec * modes[2].2)
                    + sin(p3) * modes[3].1 * exp(-sec * modes[3].2)
                let nv = nextNoise()
                lp += 0.14 * (nv - lp)
                let mallet = lp * exp(-sec * 52.0) * 0.55
                let body = Float(tanh((s + mallet) * 1.35) * min(1.0, Double(k) / 28.0))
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

        // 4. Dry wooden Hyoshigi / Shime-daiko rim clack
        func addHyoshigi(atSec: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(0.08 * sr)
            var lp = 0.0, bp = 0.0
            let lg = Float(gain * (0.52 - pan * 0.42))
            let rg = Float(gain * (0.52 + pan * 0.42))
            for k in 0..<length {
                let sec = Double(k) / sr
                let nv = nextNoise()
                lp += 0.32 * (nv - lp)
                bp += 0.14 * (lp - bp)
                let wood = (lp - bp) * 1.9 + sin(2.0 * .pi * 1680.0 * sec) * 0.22 + sin(2.0 * .pi * 2410.0 * sec) * 0.15
                let s = Float(wood * exp(-sec * 72.0) * min(1.0, Double(k) / 8.0))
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

        // 5. Distant bronze temple bell (inharmonic bronze ratios)
        func addTempleBell(atSec: Double, f0: Double, gain: Double, pan: Double) {
            let startIdx = Int((atSec * sr).rounded()) % totalSamples
            let length = Int(3.8 * sr)
            let partials: [(Double, Double, Double)] = [
                (1.0, 0.45, 0.9), (2.01, 0.22, 1.5), (2.756, 0.16, 2.2), (4.07, 0.08, 3.6)
            ]
            var lp = 0.0
            let lg = Float(gain * (0.52 - pan * 0.35))
            let rg = Float(gain * (0.52 + pan * 0.35))
            for k in 0..<length {
                let sec = Double(k) / sr
                let nv = nextNoise()
                lp += 0.12 * (nv - lp)
                let mallet = lp * exp(-sec * 42.0) * 0.25
                var b = 0.0
                for (r, g, dec) in partials {
                    b += sin(2.0 * .pi * f0 * r * sec) * g * exp(-sec * dec)
                }
                let tail = sec > 3.5 ? max(0.0, (3.8 - sec) / 0.3) : 1.0
                let s = Float((b + mallet) * min(1.0, Double(k) / 60.0) * tail)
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
        let drumGainScale: Double = theme == .crimsonCliff ? 1.18 : (theme == .bambooShrine ? 0.86 : 1.0)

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
            intenseHiFreq = 440.00; intenseMidFreq = 329.63; intenseAltHi = 392.00; intenseAltMid = 261.63; bellRoot = 220.00
        }
        for (t, fq, d, g, p) in guqinPhrases {
            addGuqin(atSec: t, freq: fq, duration: d, gain: g, pan: p, toIntense: false)
        }
        addTempleBell(atSec: 0.0, f0: bellRoot, gain: 0.16, pan: 0.25)
        addTempleBell(atSec: 8.0, f0: bellRoot * 0.75, gain: 0.15, pan: -0.25)

        // Match-Point Intense Layer: driving acoustic Shime-daiko & Hyoshigi war percussion + bold Shamisen accents
        for bar in 0..<4 {
            let b = Double(bar) * 4.0
            addODaiko(atSec: b + 0.5, f0: 84 * drumScale, gain: 0.34 * drumGainScale, pan: -0.28, toIntense: true)
            addODaiko(atSec: b + 1.0, f0: 66 * drumScale, gain: 0.42 * drumGainScale, pan: 0.22, toIntense: true)
            addODaiko(atSec: b + 2.0, f0: 92 * drumScale, gain: 0.32 * drumGainScale, pan: -0.24, toIntense: true)
            addODaiko(atSec: b + 3.0, f0: 72 * drumScale, gain: 0.40 * drumGainScale, pan: 0.26, toIntense: true)
            addODaiko(atSec: b + 3.5, f0: 88 * drumScale, gain: 0.30 * drumGainScale, pan: -0.18, toIntense: true)
            addHyoshigi(atSec: b + 1.5, gain: 0.22, pan: 0.34, toIntense: true)
            addHyoshigi(atSec: b + 3.25, gain: 0.24, pan: -0.34, toIntense: true)
            addGuqin(atSec: b + 1.0, freq: bar % 2 == 0 ? intenseHiFreq : intenseAltHi, duration: 1.1, gain: 0.34, pan: 0.32, toIntense: true)
            addGuqin(atSec: b + 2.75, freq: bar % 2 == 0 ? intenseMidFreq : intenseAltMid, duration: 1.0, gain: 0.32, pan: -0.32, toIntense: true)
        }

        // Natural temple courtyard early reflections (37ms & 71ms stereo cross-feed)
        func applyStoneHall(_ L: inout [Float], _ R: inout [Float], maxPeak: Float) {
            let d1 = Int(0.037 * sr)
            let d2 = Int(0.071 * sr)
            var outL = [Float](repeating: 0, count: totalSamples)
            var outR = [Float](repeating: 0, count: totalSamples)
            var peak: Float = 0
            for i in 0..<totalSamples {
                let i1 = (i + totalSamples - d1) % totalSamples
                let i2 = (i + totalSamples - d2) % totalSamples
                let lv = L[i] + R[i1] * 0.18 + L[i2] * 0.11
                let rv = R[i] + L[i1] * 0.18 + R[i2] * 0.11
                outL[i] = lv
                outR[i] = rv
                peak = max(peak, max(abs(lv), abs(rv)))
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
        applyStoneHall(&baseL, &baseR, maxPeak: 0.72)
        applyStoneHall(&intenseL, &intenseR, maxPeak: 0.66)

        return RenderedLoops(baseL: baseL, baseR: baseR, intenseL: intenseL, intenseR: intenseR)
    }
}
