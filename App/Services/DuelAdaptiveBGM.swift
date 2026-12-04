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
    private var graphInstalled = false
    private var synthesisTask: Task<Void, Never>?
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

    func prewarmAsync() {
        guard baseBuffer == nil, synthesisTask == nil else { return }
        let sr = sampleRate
        synthesisTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .utility) {
                Self.synthesizeLoops(sampleRate: sr)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.installBuffers(baseL: rendered.baseL, baseR: rendered.baseR,
                                intenseL: rendered.intenseL, intenseR: rendered.intenseR)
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

    private func installBuffers(baseL: [Float], baseR: [Float], intenseL: [Float], intenseR: [Float]) {
        guard baseBuffer == nil else { return }
        let fmt = format
        baseBuffer = makeStereoBuffer(left: baseL, right: baseR, format: fmt)
        intenseBuffer = makeStereoBuffer(left: intenseL, right: intenseR, format: fmt)
        guard !graphInstalled else { return }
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
            basePlayer.volume = 0.20
            intensePlayer.volume = 0.0
            eq.bands.first?.frequency = 2_400
        case .battle:
            basePlayer.volume = 0.25 - 0.06 * shadowWorldAmount
            intensePlayer.volume = 0.26 * matchPointIntensity * (1.0 - 0.25 * shadowWorldAmount)
            // Warm cinematic low-pass sweep: 3.4kHz rich Taiko/low-strings -> 680Hz deep Shadow World pulse!
            let cutoff: Float = 3_400.0 * pow(680.0 / 3_400.0, shadowWorldAmount)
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

    /// Pure deterministic synthesis of an 8-second (4-bar @ 120 BPM) Eastern D-Hirajoshi martial loop.
    nonisolated private static func synthesizeLoops(sampleRate sr: Double) -> RenderedLoops {
        let bpm = 120.0
        let beatSec = 60.0 / bpm
        let totalBeats = 16 // 4 bars of 4/4 = exactly 8.0 seconds
        let totalSamples = Int(Double(totalBeats) * beatSec * sr)
        var baseL = [Float](repeating: 0, count: totalSamples)
        var baseR = [Float](repeating: 0, count: totalSamples)
        var intenseL = [Float](repeating: 0, count: totalSamples)
        var intenseR = [Float](repeating: 0, count: totalSamples)

        // D Hirajoshi / Eastern martial pentatonic scale frequencies (Hz)
        let d2 = 73.42, a2 = 110.00, d3 = 146.83, e3 = 164.81, f3 = 174.61
        let a3 = 220.00, bb3 = 233.08, d4 = 293.66, e4 = 329.63, f4 = 349.23, a4 = 440.00

        var rng: UInt64 = 0x2026_0519
        func nextNoise() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let v = Int32(bitPattern: UInt32(truncatingIfNeeded: rng >> 32))
            return Double(v) / Double(Int32.max)
        }

        // 1. Warm atmospheric D2+A2 temple drone pad (seamless phase across exact loop period)
        let d2Cycles = (d2 * Double(totalSamples) / sr).rounded()
        let a2Cycles = (a2 * Double(totalSamples) / sr).rounded()
        for i in 0..<totalSamples {
            let phaseT = Double(i) / Double(totalSamples)
            let swell = 0.72 + 0.28 * sin(2.0 * .pi * phaseT * 2.0)
            let p1 = sin(2.0 * .pi * d2Cycles * phaseT) * 0.14
            let p2 = sin(2.0 * .pi * a2Cycles * phaseT + 0.4) * 0.08
            let p3 = sin(2.0 * .pi * (d2Cycles * 2.0) * phaseT + 1.1) * 0.04
            let v = Float((p1 + p2 + p3) * swell)
            baseL[i] += v * 0.96
            baseR[i] += v * 1.04
        }

        // Helper: add Taiko drum hit wrapping cleanly around loop boundary!
        func addTaiko(atBeat beat: Double, pitch: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((beat * beatSec * sr).rounded()) % totalSamples
            let hitLen = Int(0.42 * sr)
            var phase = 0.0
            let lg = Float(gain * (0.5 - pan * 0.45))
            let rg = Float(gain * (0.5 + pan * 0.45))
            for k in 0..<hitLen {
                let sec = Double(k) / sr
                let f = pitch * (0.56 + 0.75 * exp(-sec * 22.0))
                phase += 2.0 * .pi * f / sr
                let skin = tanh(sin(phase) * 1.7) * exp(-sec * 9.5)
                let slap = nextNoise() * exp(-sec * 65.0) * 0.26
                let sample = Float((skin + slap) * min(1.0, Double(k) / 18.0))
                let idx = (startIdx + k) % totalSamples
                if toIntense {
                    intenseL[idx] += sample * lg
                    intenseR[idx] += sample * rg
                } else {
                    baseL[idx] += sample * lg
                    baseR[idx] += sample * rg
                }
            }
        }

        // Helper: add plucked Guzheng / Shamisen string note with harmonic overtones & stereo width!
        func addGuzheng(atBeat beat: Double, freq: Double, duration: Double, gain: Double, pan: Double, toIntense: Bool) {
            let startIdx = Int((beat * beatSec * sr).rounded()) % totalSamples
            let len = Int(duration * sr)
            let lg = Float(gain * (0.55 - pan * 0.42))
            let rg = Float(gain * (0.55 + pan * 0.42))
            for k in 0..<len {
                let sec = Double(k) / sr
                let pluck = nextNoise() * exp(-sec * 85.0) * 0.22
                let vib = 1.0 + 0.004 * sin(2.0 * .pi * 5.2 * sec)
                let h1 = sin(2.0 * .pi * freq * vib * sec) * exp(-sec * 4.2) * 0.56
                let h2 = sin(2.0 * .pi * freq * 2.0 * sec) * exp(-sec * 7.8) * 0.28
                let h3 = sin(2.0 * .pi * freq * 3.0 * sec) * exp(-sec * 12.5) * 0.14
                let env = min(1.0, Double(k) / 22.0) * (sec > duration - 0.04 ? max(0, (duration - sec) / 0.04) : 1.0)
                let s = Float((pluck + h1 + h2 + h3) * env)
                let idx = (startIdx + k) % totalSamples
                if toIntense {
                    intenseL[idx] += s * lg
                    intenseR[idx] += s * rg
                } else {
                    baseL[idx] += s * lg
                    baseR[idx] += s * rg
                }
            }
        }

        // Helper: breathy Shakuhachi flute phrase
        func addFlute(atBeat beat: Double, freq: Double, duration: Double, gain: Double, pan: Double) {
            let startIdx = Int((beat * beatSec * sr).rounded()) % totalSamples
            let len = Int(duration * sr)
            let lg = Float(gain * (0.55 - pan * 0.40))
            let rg = Float(gain * (0.55 + pan * 0.40))
            var lp = 0.0
            for k in 0..<len {
                let sec = Double(k) / sr
                let t = sec / duration
                let bend = 1.0 - 0.025 * exp(-sec * 14.0) + 0.006 * sin(2.0 * .pi * 5.4 * sec)
                let tone = sin(2.0 * .pi * freq * bend * sec) * 0.52 + sin(2.0 * .pi * freq * 2.0 * sec) * 0.14
                let nv = nextNoise()
                lp += 0.18 * (nv - lp)
                let breath = (nv - lp) * 0.22
                let env = min(1.0, t / 0.14) * min(1.0, (1.0 - t) / 0.20)
                let s = Float((tone + breath) * env)
                let idx = (startIdx + k) % totalSamples
                baseL[idx] += s * lg
                baseR[idx] += s * rg
            }
        }

        // 2. Base Layer Taiko War Rhythm (4 bars)
        for bar in 0..<4 {
            let b = Double(bar * 4)
            addTaiko(atBeat: b + 0.0, pitch: 82, gain: 0.42, pan: -0.15, toIntense: false)
            addTaiko(atBeat: b + 1.5, pitch: 112, gain: 0.26, pan: 0.20, toIntense: false)
            addTaiko(atBeat: b + 2.0, pitch: 90, gain: 0.34, pan: -0.05, toIntense: false)
            addTaiko(atBeat: b + 3.25, pitch: 126, gain: 0.22, pan: 0.28, toIntense: false)
        }

        // 3. Base Layer Guzheng Pentatonic Ostinato
        let guzhengNotes: [(Double, Double, Double)] = [
            (0.0, d3, -0.35), (0.5, a3, 0.30), (1.0, f3, -0.25), (1.5, e3, 0.25),
            (2.0, d3, -0.35), (2.5, a3, 0.35), (3.0, bb3, -0.20), (3.5, a3, 0.25),
            (4.0, d3, -0.35), (4.5, d4, 0.32), (5.0, a3, -0.25), (5.5, f3, 0.20),
            (6.0, e3, -0.30), (6.5, f3, 0.28), (7.0, a3, -0.25), (7.5, e3, 0.30),
            (8.0, d3, -0.35), (8.5, a3, 0.30), (9.0, bb3, -0.25), (9.5, d4, 0.35),
            (10.0, f4, -0.20), (10.5, e4, 0.25), (11.0, d4, -0.30), (11.5, a3, 0.25),
            (12.0, bb3, -0.35), (12.5, a3, 0.30), (13.0, f3, -0.25), (13.5, e3, 0.25),
            (14.0, d3, -0.35), (14.5, a3, 0.35), (15.0, f3, -0.20), (15.5, e3, 0.25),
        ]
        for (beat, freq, pan) in guzhengNotes {
            addGuzheng(atBeat: beat, freq: freq, duration: 0.62, gain: 0.24, pan: pan, toIntense: false)
        }

        // 4. Base Layer Shakuhachi Haunted Mountain Motif
        let flutePhrase: [(Double, Double, Double)] = [
            (0.0, d4, 1.4), (2.0, f4, 0.9), (3.0, e4, 0.9),
            (4.0, d4, 1.7), (6.5, a3, 1.2),
            (8.0, bb3, 1.3), (10.0, d4, 0.9), (11.0, f4, 0.9),
            (12.0, a4, 1.5), (14.0, e4, 1.7),
        ]
        for (beat, freq, dur) in flutePhrase {
            addFlute(atBeat: beat, freq: freq, duration: dur * beatSec, gain: 0.16, pan: 0.18)
        }

        // 5. Intense Match-Point Layer (Double-time Taiko & driving Shamisen staccato)
        for step in 0..<32 {
            let beat = Double(step) * 0.5
            let accented = step % 4 == 0 || step % 8 == 3
            addTaiko(atBeat: beat, pitch: accented ? 148 : 196, gain: accented ? 0.32 : 0.16,
                     pan: step % 2 == 0 ? -0.38 : 0.38, toIntense: true)
            let riff = [d4, a3, d4, f4, e4, d4, bb3, a3][step % 8]
            addGuzheng(atBeat: beat, freq: riff, duration: 0.28, gain: 0.20,
                       pan: step % 2 == 0 ? 0.35 : -0.35, toIntense: true)
        }

        // Normalize safely to keep ample headroom beneath combat SFX
        func limitPeak(_ arr: inout [Float], maxPeak: Float) {
            var peak: Float = 0
            for v in arr { peak = max(peak, abs(v)) }
            guard peak > maxPeak, peak > 0 else { return }
            let scale = maxPeak / peak
            for i in arr.indices { arr[i] *= scale }
        }
        limitPeak(&baseL, maxPeak: 0.72)
        limitPeak(&baseR, maxPeak: 0.72)
        limitPeak(&intenseL, maxPeak: 0.68)
        limitPeak(&intenseR, maxPeak: 0.68)

        return RenderedLoops(baseL: baseL, baseR: baseR, intenseL: intenseL, intenseR: intenseR)
    }
}
