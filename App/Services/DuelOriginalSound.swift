import AVFoundation
import Foundation

/// 100% original procedural martial combat SFX player for Shadow Arena mode.
/// Pre-synthesizes every `DuelOriginalAudioPCM.Cue` buffer once and plays them through a
/// bounded 14-voice `AVAudioEngine` pool (5 voices reserved for impact layers so footsteps / whooshes
/// never steal a hit crunch) with zero disk I/O during combat frames.
@MainActor
final class DuelOriginalSound: NSObject {
    static let shared = DuelOriginalSound()

    private let engine = AVAudioEngine()
    private let voiceBusMixer = AVAudioMixerNode()
    private let stageReverb = AVAudioUnitReverb()
    private var busAttached = false
    private let format = AVAudioFormat(
        standardFormatWithSampleRate: Double(DuelOriginalAudioPCM.sampleRate),
        channels: 1
    )!
    private let stereoFormat = AVAudioFormat(
        standardFormatWithSampleRate: Double(DuelOriginalAudioPCM.sampleRate),
        channels: 2
    )!
    private struct Voice {
        let player: AVAudioPlayerNode
        let mixer: AVAudioMixerNode
        let varispeed: AVAudioUnitVarispeed
    }
    private var voices: [Voice] = []
    private var buffers: [DuelOriginalAudioPCM.Cue: [AVAudioPCMBuffer]] = [:]
    private var cueRoundRobin: [DuelOriginalAudioPCM.Cue: Int] = [:]
    private var nextVoice = 0
    private var nextImpactVoice = 0
    private static let voiceCount = 10
    private static let impactVoiceCount = 4
    private let audioDispatchQueue = DispatchQueue(label: "com.wumind.duel.sfx.dispatch", qos: .userInteractive)
    private struct VoicePlayPayload: @unchecked Sendable {
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        let mixer: AVAudioMixerNode
        let varispeed: AVAudioUnitVarispeed
        let buffer: AVAudioPCMBuffer
        let volume: Float
        let pan: Float
        let rate: Float
    }
    private static let impactCues: Set<DuelOriginalAudioPCM.Cue> = [
        .hitLight, .hitHeavy, .headHit, .criticalHit, .blockClang, .guardBreak, .throwSlam, .koFinishBoom,
        .odachiSlice, .axeCleave, .greatswordChime, .ninjatoTwinSlice,
        .perfectParryRing, .bladeClashGrind, .beastRoar,
        .emperorBeastClaw, .legionChainRattle, .monkeyStaffCrack,
        .unblockableWarn, .shadowActivate, .lightForm, .flameForm, .roundGong,
        .phase2SlowMoBoom, .shunGokuSlash, .warhorseGallop, .emperorVoidRoar
    ]
    private var pitchSeed: UInt64 = 0x5A17_BEEF
    private var active = false
    private var interrupted = false
    private(set) var running = false
    private var lifecycleEpoch: UInt64 = 0
    private var prewarmTask: Task<Void, Never>?

    private struct ReverbConfigPayload: @unchecked Sendable {
        let reverb: AVAudioUnitReverb
        let preset: AVAudioUnitReverbPreset
        let wetDryMix: Float
    }

    private struct EngineStartPayload: @unchecked Sendable {
        let engine: AVAudioEngine
        let players: [AVAudioPlayerNode]
        let mixers: [AVAudioMixerNode]
        let varispeeds: [AVAudioUnitVarispeed]
        let voiceBusMixer: AVAudioMixerNode
        let stageReverb: AVAudioUnitReverb
    }

    override init() {
        super.init()
        let initReverb = ReverbConfigPayload(reverb: stageReverb, preset: .mediumHall, wetDryMix: 11)
        audioDispatchQueue.async {
            initReverb.reverb.loadFactoryPreset(initReverb.preset)
            initReverb.reverb.wetDryMix = initReverb.wetDryMix
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interruption(_:)),
                           name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(configurationChanged),
                           name: .AVAudioEngineConfigurationChange, object: engine)
        center.addObserver(self, selector: #selector(routeChanged(_:)),
                           name: AVAudioSession.routeChangeNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Tunes subtle environmental space acoustics to match the active combat courtyard off the main thread.
    func setStageTheme(_ theme: DuelStageTheme) {
        let preset: AVAudioUnitReverbPreset
        let mix: Float
        switch theme {
        case .sanctuary:
            preset = .mediumHall; mix = 11
        case .bambooShrine:
            preset = .smallRoom; mix = 8
        case .crimsonCliff:
            preset = .largeHall; mix = 14
        case .frostBridge:
            preset = .mediumHall2; mix = 12
        }
        let payload = ReverbConfigPayload(reverb: stageReverb, preset: preset, wetDryMix: mix)
        audioDispatchQueue.async {
            payload.reverb.loadFactoryPreset(payload.preset)
            payload.reverb.wetDryMix = payload.wetDryMix
        }
    }

    var isPrewarmed: Bool { !voices.isEmpty }

    /// Awaits background SFX buffer synthesis & voice installation inside the loading screen so
    /// Round-1 intro foley cues NEVER drop on first launch.
    func prewarmAndWait() async {
        if !voices.isEmpty { return }
        if prewarmTask == nil {
            prewarmAsync()
        }
        if let pending = prewarmTask {
            await pending.value
        }
    }

    /// Loads bundled studio Foley WAV/CAF round-robin variations (`<cue>_01.wav..04.wav`) when present,
    /// falling back cleanly to 3 subtle spectral round-robin procedural variations off the main thread.
    func prewarmAsync() {
        guard voices.isEmpty, prewarmTask == nil else { return }
        let cues = DuelOriginalAudioPCM.Cue.allCases
        let targetRate = Double(DuelOriginalAudioPCM.sampleRate)
        prewarmTask = Task { [weak self] in
            let prepared: [(DuelOriginalAudioPCM.Cue, [[Float]])] = await Task.detached(priority: .utility) {
                cues.map { cue in
                    let external = Self.loadBundledStudioVariations(for: cue, targetSampleRate: targetRate)
                    if !external.isEmpty {
                        return (cue, external)
                    }
                    let base = DuelOriginalAudioPCM.samples(for: cue)
                    return (cue, Self.proceduralRoundRobinVariations(from: base))
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            self.installBuffersIfNeeded(prepared)
            self.prewarmTask = nil
            if self.active && !self.interrupted && !self.running {
                self.startEngine()
            }
        }
    }

    /// Generates 3 organic round-robin takes (neutral, slightly warmer body, slightly brighter edge)
    /// so rapid jab strings, footsteps, and guard clangs never exhibit robotic machine-gun repetition.
    private nonisolated static func proceduralRoundRobinVariations(from base: [Float]) -> [[Float]] {
        guard base.count > 64 else { return [base] }
        var warm = [Float](repeating: 0, count: base.count)
        var bright = [Float](repeating: 0, count: base.count)
        var lpWarm: Float = 0
        var prev: Float = 0
        for i in 0..<base.count {
            let x = base[i]
            lpWarm += 0.62 * (x - lpWarm)
            warm[i] = max(-0.96, min(0.96, x * 0.72 + lpWarm * 0.28))
            let diff = x - prev
            prev = x
            bright[i] = max(-0.96, min(0.96, x * 0.92 + diff * 0.14))
        }
        return [base, warm, bright]
    }

    private nonisolated static func loadBundledStudioVariations(
        for cue: DuelOriginalAudioPCM.Cue,
        targetSampleRate: Double
    ) -> [[Float]] {
        let base = cue.rawValue
        let exts = ["wav", "caf", "m4a"]
        let subdirs: [String?] = ["DuelAudio/SFX", "SFX", nil]
        var urls: [URL] = []
        for idx in 1...4 {
            let name = String(format: "%@_%02d", base, idx)
            if let found = firstBundleURL(name: name, exts: exts, subdirs: subdirs) {
                urls.append(found)
            }
        }
        if urls.isEmpty, let single = firstBundleURL(name: base, exts: exts, subdirs: subdirs) {
            urls.append(single)
        }
        return urls.compactMap { decodeMonoFloatSamples(from: $0, targetSampleRate: targetSampleRate) }
    }

    private nonisolated static func firstBundleURL(name: String, exts: [String], subdirs: [String?]) -> URL? {
        for sub in subdirs {
            for ext in exts {
                if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: sub) {
                    return url
                }
            }
        }
        return nil
    }

    private nonisolated static func decodeMonoFloatSamples(from url: URL, targetSampleRate: Double) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let srcFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let srcBuf = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else { return nil }
        do { try file.read(into: srcBuf) } catch { return nil }
        let srcFrames = Int(srcBuf.frameLength)
        guard srcFrames > 0, !srcFormat.isInterleaved, let channelData = srcBuf.floatChannelData else { return nil }
        let channelCount = max(1, Int(srcFormat.channelCount))
        var mono = [Float](repeating: 0, count: srcFrames)
        if channelCount == 1 {
            let ptr = channelData[0]
            for i in 0..<srcFrames {
                mono[i] = ptr[i]
            }
        } else {
            let scale = 1.0 / Float(channelCount)
            for i in 0..<srcFrames {
                var sum: Float = 0
                for ch in 0..<channelCount {
                    sum += channelData[ch][i]
                }
                mono[i] = sum * scale
            }
        }
        let srcRate = srcFormat.sampleRate
        if abs(srcRate - targetSampleRate) < 1.0 || srcRate <= 0 {
            return mono
        }
        let step = srcRate / max(1.0, targetSampleRate)
        let outFrames = max(1, Int(floor(Double(srcFrames) / step)))
        var resampled = [Float](repeating: 0, count: outFrames)
        for i in 0..<outFrames {
            let pos = Double(i) * step
            let idx = Int(pos)
            if idx >= srcFrames - 1 {
                resampled[i] = mono[srcFrames - 1]
            } else {
                let frac = Float(pos - Double(idx))
                resampled[i] = mono[idx] + (mono[idx + 1] - mono[idx]) * frac
            }
        }
        return resampled
    }

    func setActive(_ isActive: Bool) {
        active = isActive
        if !isActive {
            pause()
            return
        }
        interrupted = false
        resume()
    }

    private func installBuffersIfNeeded(_ prepared: [(DuelOriginalAudioPCM.Cue, [[Float]])]) {
        guard voices.isEmpty else { return }
        if !busAttached {
            engine.attach(voiceBusMixer)
            engine.attach(stageReverb)
            // Multi-input sub-mixer sums all 14 voices cleanly before the single-input stageReverb unit!
            engine.connect(voiceBusMixer, to: stageReverb, format: nil)
            engine.connect(stageReverb, to: engine.mainMixerNode, format: nil)
            busAttached = true
        }
        for (cue, variations) in prepared {
            var cueBuffers: [AVAudioPCMBuffer] = []
            for samples in variations {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                                    frameCapacity: AVAudioFrameCount(samples.count)),
                      let channel = buffer.floatChannelData?[0] else { continue }
                buffer.frameLength = AVAudioFrameCount(samples.count)
                samples.withUnsafeBufferPointer { src in
                    channel.update(from: src.baseAddress!, count: src.count)
                }
                cueBuffers.append(buffer)
            }
            if !cueBuffers.isEmpty {
                buffers[cue] = cueBuffers
            }
        }
        for _ in 0..<Self.voiceCount {
            let player = AVAudioPlayerNode()
            let mixer = AVAudioMixerNode()
            let varispeed = AVAudioUnitVarispeed()
            engine.attach(player)
            engine.attach(mixer)
            engine.attach(varispeed)
            // Mono player -> stereo voice mixer (native pan) -> stereo varispeed -> voiceBusMixer -> stageReverb -> mainMixerNode.
            engine.connect(player, to: mixer, format: format)
            engine.connect(mixer, to: varispeed, format: stereoFormat)
            engine.connect(varispeed, to: voiceBusMixer, format: stereoFormat)
            player.volume = 0.72
            voices.append(Voice(player: player, mixer: mixer, varispeed: varispeed))
        }
        let prepEngine = EnginePausePayload(engine: engine, players: [])
        audioDispatchQueue.async {
            prepEngine.engine.prepare()
        }
    }

    private func loadIfNeeded() {
        guard voices.isEmpty else { return }
        let synthesized = DuelOriginalAudioPCM.Cue.allCases.map { ($0, [DuelOriginalAudioPCM.samples(for: $0)]) }
        installBuffersIfNeeded(synthesized)
    }

    private func resume() {
        guard active, !interrupted, !running else { return }
        if voices.isEmpty {
            // If prewarm is already in progress, let it finish and call startEngine() without blocking UI.
            if prewarmTask != nil { return }
            prewarmAsync()
            return
        }
        startEngine()
    }

    private var voicesVerifiedConnected = false

    private func startEngine() {
        guard active, !interrupted, !running, !voices.isEmpty else { return }
        lifecycleEpoch &+= 1
        let epoch = lifecycleEpoch
        let payload = EngineStartPayload(
            engine: engine,
            players: voices.map(\.player),
            mixers: voices.map(\.mixer),
            varispeeds: voices.map(\.varispeed),
            voiceBusMixer: voiceBusMixer,
            stageReverb: stageReverb
        )
        audioDispatchQueue.async { [weak self] in
            var started = false
            var allConnected = false
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.ambient, mode: .default)
                try? session.setPreferredIOBufferDuration(0.012)
                try session.setActive(true)
                if payload.engine.outputNode.outputFormat(forBus: 0).channelCount > 0 {
                    payload.engine.prepare()
                    try payload.engine.start()
                    if payload.engine.isRunning {
                        let busOK = !payload.engine.outputConnectionPoints(for: payload.voiceBusMixer, outputBus: 0).isEmpty
                            && !payload.engine.outputConnectionPoints(for: payload.stageReverb, outputBus: 0).isEmpty
                        allConnected = busOK
                        for idx in payload.players.indices {
                            let connected = busOK
                                && !payload.engine.outputConnectionPoints(for: payload.players[idx], outputBus: 0).isEmpty
                                && !payload.engine.outputConnectionPoints(for: payload.mixers[idx], outputBus: 0).isEmpty
                                && !payload.engine.outputConnectionPoints(for: payload.varispeeds[idx], outputBus: 0).isEmpty
                            if connected {
                                payload.players[idx].play()
                            } else {
                                allConnected = false
                            }
                        }
                        started = true
                    }
                }
            } catch {
                started = false
                allConnected = false
            }
            let didStart = started
            let connected = allConnected
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.lifecycleEpoch == epoch, self.active, !self.interrupted else {
                    if didStart {
                        let stopPayload = EnginePausePayload(engine: payload.engine, players: payload.players)
                        self.audioDispatchQueue.async {
                            for p in stopPayload.players { p.stop() }
                            stopPayload.engine.pause()
                        }
                    }
                    return
                }
                self.voicesVerifiedConnected = connected
                self.running = didStart
            }
        }
    }

    private struct EnginePausePayload: @unchecked Sendable {
        let engine: AVAudioEngine
        let players: [AVAudioPlayerNode]
    }

    private func pause() {
        lifecycleEpoch &+= 1
        running = false
        voicesVerifiedConnected = false
        nextVoice = 0
        nextImpactVoice = 0
        let payload = EnginePausePayload(engine: engine, players: voices.map(\.player))
        audioDispatchQueue.async {
            for player in payload.players {
                player.stop()
            }
            payload.engine.pause()
        }
    }

    /// Maps fighter arena millimeter X (0...10_000, center 5_000) into subtle stereo pan (-0.75...0.75).
    static func stereoPan(forArenaX mm: Int) -> Float {
        let normalized = (Float(mm) - 5000.0) / 3800.0
        return max(-0.75, min(0.75, normalized))
    }

    private func nextPitchRate(jitter: Float) -> Float {
        guard jitter > 0.001 else { return 1.0 }
        pitchSeed = pitchSeed &* 6364136223846793005 &+ 1442695040888963407
        let unit = Float((pitchSeed >> 33) & 0xFFFF) / 65535.0
        return 1.0 + (unit * 2.0 - 1.0) * jitter
    }

    func play(_ cue: DuelOriginalAudioPCM.Cue, volume: Float = 0.72, pan: Float = 0, pitchJitter: Float = 0.05, pitchScale: Float = 1.0) {
        guard !DuelControlPreferences.shared.sfxMuted,
              active, !interrupted, running, voicesVerifiedConnected,
              let variations = buffers[cue], !variations.isEmpty, !voices.isEmpty else { return }
        let rrIndex = cueRoundRobin[cue, default: 0]
        let buffer = variations[rrIndex % variations.count]
        cueRoundRobin[cue] = (rrIndex + 1) % variations.count
        let voice: Voice
        if voices.count > Self.impactVoiceCount + 1 {
            let generalCount = voices.count - Self.impactVoiceCount
            if Self.impactCues.contains(cue) {
                voice = voices[generalCount + nextImpactVoice % Self.impactVoiceCount]
                nextImpactVoice = (nextImpactVoice + 1) % Self.impactVoiceCount
            } else {
                voice = voices[nextVoice % generalCount]
                nextVoice = (nextVoice + 1) % generalCount
            }
        } else {
            voice = voices[nextVoice % voices.count]
            nextVoice = (nextVoice + 1) % voices.count
        }
        let payload = VoicePlayPayload(
            engine: engine,
            player: voice.player,
            mixer: voice.mixer,
            varispeed: voice.varispeed,
            buffer: buffer,
            volume: min(1.0, max(0.0, volume)),
            pan: max(-1.0, min(1.0, pan)),
            rate: max(0.5, min(2.0, nextPitchRate(jitter: pitchJitter) * pitchScale))
        )
        audioDispatchQueue.async {
            guard payload.engine.isRunning else { return }
            payload.player.volume = payload.volume
            payload.mixer.pan = payload.pan
            payload.varispeed.rate = payload.rate
            if !payload.player.isPlaying {
                payload.player.play()
            }
            payload.player.scheduleBuffer(payload.buffer, at: nil, options: .interrupts, completionHandler: nil)
        }
    }

    @objc nonisolated private func interruption(_ note: Notification) {
        guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        Task { @MainActor [weak self] in
            guard let self else { return }
            if type == AVAudioSession.InterruptionType.began.rawValue {
                self.interrupted = true
                self.pause()
            } else {
                self.interrupted = false
                if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) || self.active {
                    self.resume()
                }
            }
        }
    }

    @objc nonisolated private func configurationChanged() {
        Task { @MainActor [weak self] in
            self?.pause()
            self?.resume()
        }
    }

    @objc nonisolated private func routeChanged(_ note: Notification) {
        let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pause()
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                // Rebuild audio route cleanly on speaker only when user resumes or reconnects a device;
                // never keep `interrupted` stuck forever once active session resumes!
                self.interrupted = true
            } else {
                self.interrupted = false
                self.resume()
            }
        }
    }
}
