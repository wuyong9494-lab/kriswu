import AudioToolbox
import AVFoundation
import Foundation
import QuartzCore

/// Centralized AVAudioSession configurator shared by `DuelOriginalSound` and `DuelAdaptiveBGM`
/// so concurrent SFX/BGM starts never race on `AVAudioSession.sharedInstance()`.
enum DuelAudioSessionCoordinator {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var configured = false
    }
    private static let state = State()

    static func activateAmbientSession() throws {
        state.lock.lock()
        defer { state.lock.unlock() }
        let session = AVAudioSession.sharedInstance()
        if !state.configured || session.category != .ambient || session.mode != .default {
            try session.setCategory(.ambient, mode: .default)
            try? session.setPreferredIOBufferDuration(0.012)
            state.configured = true
        }
        try session.setActive(true)
    }

    static func markNeedsReconfigure() {
        state.lock.lock()
        state.configured = false
        state.lock.unlock()
    }
}

/// 100% original procedural martial combat SFX player for Shadow Arena mode.
/// Pre-synthesizes every `DuelOriginalAudioPCM.Cue` buffer once and plays them through a
/// bounded 14-voice `AVAudioEngine` pool (6 voices reserved for impact layers, 8 general,
/// preferring idle voices before stealing, and brickwall-limited via Apple's PeakLimiter)
/// with all AVAudioEngine graph mutations strictly serialized onto `audioDispatchQueue`.
@MainActor
final class DuelOriginalSound: NSObject {
    static let shared = DuelOriginalSound()

    private struct Voice {
        let player: AVAudioPlayerNode
        let mixer: AVAudioMixerNode
        let varispeed: AVAudioUnitVarispeed
    }

    /// Exclusively accessed on `audioDispatchQueue` — eliminates all main-thread vs audio-queue
    /// AVAudioEngine graph data races and enables clean teardown/rebuild on mediaServicesWereReset.
    private final class SFXAudioGraph: @unchecked Sendable {
        let monoFormat = AVAudioFormat(
            standardFormatWithSampleRate: Double(DuelOriginalAudioPCM.sampleRate),
            channels: 1
        )!
        let stereoFormat = AVAudioFormat(
            standardFormatWithSampleRate: Double(DuelOriginalAudioPCM.sampleRate),
            channels: 2
        )!
        var engine = AVAudioEngine()
        var voiceBusMixer = AVAudioMixerNode()
        var stageReverb = AVAudioUnitReverb()
        var peakLimiter = SFXAudioGraph.makePeakLimiter()
        var voices: [Voice] = []
        var busAttached = false
        var startEpoch: UInt64 = 0
        var reverbPresetRaw: Int = AVAudioUnitReverbPreset.mediumHall.rawValue
        var reverbWetDryMix: Float = 11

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

        func installOrRebuild(voiceCount: Int) {
            for voice in voices { voice.player.stop() }
            if engine.isRunning { engine.stop() }
            engine.reset()
            engine = AVAudioEngine()
            voiceBusMixer = AVAudioMixerNode()
            stageReverb = AVAudioUnitReverb()
            peakLimiter = Self.makePeakLimiter()
            voices.removeAll(keepingCapacity: true)
            busAttached = false

            if let preset = AVAudioUnitReverbPreset(rawValue: reverbPresetRaw) {
                stageReverb.loadFactoryPreset(preset)
            }
            stageReverb.wetDryMix = reverbWetDryMix
            voiceBusMixer.outputVolume = 0.88

            engine.attach(voiceBusMixer)
            engine.attach(stageReverb)
            engine.attach(peakLimiter)
            engine.connect(voiceBusMixer, to: stageReverb, format: stereoFormat)
            engine.connect(stageReverb, to: peakLimiter, format: stereoFormat)
            engine.connect(peakLimiter, to: engine.mainMixerNode, format: nil)
            busAttached = true

            for _ in 0..<voiceCount {
                let player = AVAudioPlayerNode()
                let mixer = AVAudioMixerNode()
                let varispeed = AVAudioUnitVarispeed()
                engine.attach(player)
                engine.attach(mixer)
                engine.attach(varispeed)
                engine.connect(player, to: mixer, format: monoFormat)
                engine.connect(mixer, to: varispeed, format: stereoFormat)
                engine.connect(varispeed, to: voiceBusMixer, format: stereoFormat)
                player.volume = 0.72
                voices.append(Voice(player: player, mixer: mixer, varispeed: varispeed))
            }
            let outFmt = engine.outputNode.outputFormat(forBus: 0)
            if outFmt.channelCount > 0 && outFmt.sampleRate > 0 && outFmt.sampleRate.isFinite {
                engine.prepare()
            }
        }

        func ensureConnections() {
            guard busAttached else { return }
            if engine.outputConnectionPoints(for: voiceBusMixer, outputBus: 0).isEmpty {
                engine.connect(voiceBusMixer, to: stageReverb, format: stereoFormat)
            }
            if engine.outputConnectionPoints(for: stageReverb, outputBus: 0).isEmpty {
                engine.connect(stageReverb, to: peakLimiter, format: stereoFormat)
            }
            if engine.outputConnectionPoints(for: peakLimiter, outputBus: 0).isEmpty {
                engine.connect(peakLimiter, to: engine.mainMixerNode, format: nil)
            }
            for voice in voices {
                if engine.outputConnectionPoints(for: voice.player, outputBus: 0).isEmpty {
                    engine.connect(voice.player, to: voice.mixer, format: monoFormat)
                }
                if engine.outputConnectionPoints(for: voice.mixer, outputBus: 0).isEmpty {
                    engine.connect(voice.mixer, to: voice.varispeed, format: stereoFormat)
                }
                if engine.outputConnectionPoints(for: voice.varispeed, outputBus: 0).isEmpty {
                    engine.connect(voice.varispeed, to: voiceBusMixer, format: stereoFormat)
                }
            }
        }

        func allVoicesConnected() -> Bool {
            guard busAttached, !voices.isEmpty else { return false }
            guard !engine.outputConnectionPoints(for: voiceBusMixer, outputBus: 0).isEmpty,
                  !engine.outputConnectionPoints(for: stageReverb, outputBus: 0).isEmpty,
                  !engine.outputConnectionPoints(for: peakLimiter, outputBus: 0).isEmpty else {
                return false
            }
            for voice in voices {
                if engine.outputConnectionPoints(for: voice.player, outputBus: 0).isEmpty
                    || engine.outputConnectionPoints(for: voice.mixer, outputBus: 0).isEmpty
                    || engine.outputConnectionPoints(for: voice.varispeed, outputBus: 0).isEmpty {
                    return false
                }
            }
            return true
        }
    }

    private let graph = SFXAudioGraph()
    private let format = AVAudioFormat(
        standardFormatWithSampleRate: Double(DuelOriginalAudioPCM.sampleRate),
        channels: 1
    )!
    private var buffers: [DuelOriginalAudioPCM.Cue: [AVAudioPCMBuffer]] = [:]
    private var cueRoundRobin: [DuelOriginalAudioPCM.Cue: Int] = [:]
    private var voiceBusyUntil: [CFTimeInterval] = []
    private var nextVoice = 0
    private var nextImpactVoice = 0
    private static let voiceCount = 14
    private static let impactVoiceCount = 6
    private let audioDispatchQueue = DispatchQueue(label: "com.wumind.duel.sfx.dispatch", qos: .userInteractive)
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
    private var starting = false
    private(set) var running = false
    private var voicesInstalled = false
    private var voicesVerifiedConnected = false
    private var lifecycleEpoch: UInt64 = 0
    private var prewarmTask: Task<Void, Never>?
    private var onDemandIdleTask: Task<Void, Never>?

    private struct VoicePlayPayload: @unchecked Sendable {
        let graph: SFXAudioGraph
        let voiceIndex: Int
        let buffer: AVAudioPCMBuffer
        let volume: Float
        let pan: Float
        let rate: Float
    }

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interruption(_:)),
                           name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(configurationChanged(_:)),
                           name: .AVAudioEngineConfigurationChange, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)),
                           name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(mediaServicesReset),
                           name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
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
        let presetRaw = preset.rawValue
        let g = graph
        audioDispatchQueue.async {
            g.reverbPresetRaw = presetRaw
            g.reverbWetDryMix = mix
            if let resolved = AVAudioUnitReverbPreset(rawValue: presetRaw) {
                g.stageReverb.loadFactoryPreset(resolved)
            }
            g.stageReverb.wetDryMix = mix
        }
    }

    var isPrewarmed: Bool { voicesInstalled }

    /// Awaits background SFX buffer synthesis & voice installation inside the loading screen so
    /// Round-1 intro foley cues NEVER drop on first launch.
    func prewarmAndWait() async {
        if voicesInstalled { return }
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
        guard !voicesInstalled, prewarmTask == nil else { return }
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
        onDemandIdleTask?.cancel()
        onDemandIdleTask = nil
        active = isActive
        if !isActive {
            pause()
            return
        }
        interrupted = false
        resume()
    }

    /// Plays a one-shot flourish SFX outside an active battle (e.g. tapping a hero in the 3D lobby),
    /// waking the SFX engine briefly and auto-pausing after idle so lobby taps are never silent.
    func playOnDemand(_ cue: DuelOriginalAudioPCM.Cue, volume: Float = 0.72, pan: Float = 0, pitchJitter: Float = 0.05, pitchScale: Float = 1.0) {
        guard !DuelControlPreferences.shared.sfxMuted else { return }
        if active && running && voicesVerifiedConnected {
            play(cue, volume: volume, pan: pan, pitchJitter: pitchJitter, pitchScale: pitchScale)
            return
        }
        onDemandIdleTask?.cancel()
        active = true
        interrupted = false
        onDemandIdleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.prewarmAndWait()
            guard !Task.isCancelled else { return }
            if !self.running {
                self.startEngine()
                // Give audioDispatchQueue a brief moment to start the engine before firing the one-shot.
                try? await Task.sleep(nanoseconds: 85_000_000)
            }
            guard !Task.isCancelled else { return }
            self.play(cue, volume: volume, pan: pan, pitchJitter: pitchJitter, pitchScale: pitchScale)
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            // Only auto-pause if a real battle did not take ownership via setActive(true).
            if self.onDemandIdleTask != nil {
                self.onDemandIdleTask = nil
                self.active = false
                self.pause()
            }
        }
    }

    private func installBuffersIfNeeded(_ prepared: [(DuelOriginalAudioPCM.Cue, [[Float]])]) {
        guard !voicesInstalled else { return }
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
        voiceBusyUntil = [CFTimeInterval](repeating: 0, count: Self.voiceCount)
        voicesInstalled = true
        let g = graph
        let count = Self.voiceCount
        audioDispatchQueue.async {
            g.installOrRebuild(voiceCount: count)
        }
    }

    private func resume() {
        guard active, !interrupted, !running else { return }
        if !voicesInstalled {
            if prewarmTask != nil { return }
            prewarmAsync()
            return
        }
        startEngine()
    }

    private func startEngine(forceRebuild: Bool = false) {
        guard active, !interrupted, !running, (!starting || forceRebuild), voicesInstalled else { return }
        starting = true
        lifecycleEpoch &+= 1
        let epoch = lifecycleEpoch
        let g = graph
        let count = Self.voiceCount
        audioDispatchQueue.async { [weak self] in
            g.startEpoch = epoch
            var started = false
            var allConnected = false
            do {
                try DuelAudioSessionCoordinator.activateAmbientSession()
                if forceRebuild || !g.busAttached || g.voices.isEmpty {
                    g.installOrRebuild(voiceCount: count)
                } else {
                    g.ensureConnections()
                }
                let outFmt = g.engine.outputNode.outputFormat(forBus: 0)
                if outFmt.channelCount > 0 && outFmt.sampleRate > 0 && outFmt.sampleRate.isFinite {
                    g.engine.prepare()
                    try g.engine.start()
                    if g.engine.isRunning {
                        allConnected = g.allVoicesConnected()
                        if allConnected {
                            for voice in g.voices {
                                voice.player.play()
                            }
                            started = true
                        }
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
                if self.lifecycleEpoch == epoch {
                    self.starting = false
                }
                guard self.lifecycleEpoch == epoch, self.active, !self.interrupted else {
                    // Roll back only if playback should stay stopped AND no newer epoch took ownership on audioDispatchQueue.
                    if didStart && (!self.active || self.interrupted) {
                        self.audioDispatchQueue.async {
                            guard g.startEpoch == epoch else { return }
                            for voice in g.voices { voice.player.stop() }
                            g.engine.pause()
                        }
                    }
                    return
                }
                self.voicesVerifiedConnected = connected
                self.running = didStart
            }
        }
    }

    private func pause() {
        lifecycleEpoch &+= 1
        let pauseEpoch = lifecycleEpoch
        starting = false
        running = false
        voicesVerifiedConnected = false
        nextVoice = 0
        nextImpactVoice = 0
        for i in voiceBusyUntil.indices { voiceBusyUntil[i] = 0 }
        let g = graph
        audioDispatchQueue.async {
            g.startEpoch = pauseEpoch
            for voice in g.voices {
                voice.player.stop()
            }
            g.engine.pause()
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

    private func pickVoiceIndex(isImpact: Bool, now: CFTimeInterval) -> Int {
        let generalCount = Self.voiceCount - Self.impactVoiceCount
        let start = isImpact ? generalCount : 0
        let count = isImpact ? Self.impactVoiceCount : generalCount
        let cursor = isImpact ? nextImpactVoice : nextVoice

        // Prefer the first idle voice starting from our round-robin cursor; if all voices in the lane
        // are currently active, steal the voice whose scheduled buffer expires earliest.
        var chosen = start + (cursor % count)
        var earliestExpiry = CFTimeInterval.greatestFiniteMagnitude
        var foundIdle = false
        for step in 0..<count {
            let idx = start + ((cursor + step) % count)
            let expiry = idx < voiceBusyUntil.count ? voiceBusyUntil[idx] : 0
            if expiry <= now {
                chosen = idx
                foundIdle = true
                break
            }
            if expiry < earliestExpiry {
                earliestExpiry = expiry
                chosen = idx
            }
        }
        if isImpact {
            nextImpactVoice = (foundIdle ? (chosen - start + 1) : (cursor + 1)) % count
        } else {
            nextVoice = (foundIdle ? (chosen - start + 1) : (cursor + 1)) % count
        }
        return chosen
    }

    func play(_ cue: DuelOriginalAudioPCM.Cue, volume: Float = 0.72, pan: Float = 0, pitchJitter: Float = 0.05, pitchScale: Float = 1.0) {
        guard !DuelControlPreferences.shared.sfxMuted,
              active, !interrupted, running, voicesVerifiedConnected,
              voicesInstalled,
              let variations = buffers[cue], !variations.isEmpty else { return }
        let rrIndex = cueRoundRobin[cue, default: 0]
        let buffer = variations[rrIndex % variations.count]
        cueRoundRobin[cue] = (rrIndex + 1) % variations.count

        let rate = max(0.5, min(2.0, nextPitchRate(jitter: pitchJitter) * pitchScale))
        let now = CACurrentMediaTime()
        let voiceIndex = pickVoiceIndex(isImpact: Self.impactCues.contains(cue), now: now)
        let durSec = Double(buffer.frameLength) / (Double(DuelOriginalAudioPCM.sampleRate) * Double(rate))
        if voiceIndex < voiceBusyUntil.count {
            voiceBusyUntil[voiceIndex] = now + durSec
        }

        let payload = VoicePlayPayload(
            graph: graph,
            voiceIndex: voiceIndex,
            buffer: buffer,
            volume: min(1.0, max(0.0, volume)),
            pan: max(-1.0, min(1.0, pan)),
            rate: rate
        )
        audioDispatchQueue.async {
            let g = payload.graph
            guard g.engine.isRunning, payload.voiceIndex < g.voices.count else { return }
            let voice = g.voices[payload.voiceIndex]
            voice.player.volume = payload.volume
            voice.mixer.pan = payload.pan
            voice.varispeed.rate = payload.rate
            if !voice.player.isPlaying {
                voice.player.play()
            }
            voice.player.scheduleBuffer(payload.buffer, at: nil, options: .interrupts, completionHandler: nil)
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

    @objc nonisolated private func configurationChanged(_ note: Notification) {
        let senderID = (note.object as AnyObject?).map(ObjectIdentifier.init)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let g = self.graph
            self.audioDispatchQueue.async { [weak self] in
                guard senderID == nil || senderID == ObjectIdentifier(g.engine) else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.pause()
                    if self.active && !self.interrupted && self.voicesInstalled {
                        self.startEngine(forceRebuild: false)
                    }
                }
            }
        }
    }

    @objc nonisolated private func routeChanged(_ note: Notification) {
        let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pause()
            // Re-arm cleanly on the new output route (including headphone unplug -> built-in speaker)
            // instead of leaving `interrupted = true` stuck permanently.
            self.interrupted = false
            if self.active && self.voicesInstalled {
                let rebuild = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                self.startEngine(forceRebuild: rebuild)
            }
        }
    }

    @objc nonisolated private func mediaServicesReset() {
        DuelAudioSessionCoordinator.markNeedsReconfigure()
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pause()
            self.interrupted = false
            if self.active && self.voicesInstalled {
                self.startEngine(forceRebuild: true)
            }
        }
    }
}
