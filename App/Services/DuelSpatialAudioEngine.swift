import Foundation
#if canImport(AVFoundation) && os(iOS)
import AVFoundation

@MainActor
final class DuelSpatialAudioEngine {
    static let shared = DuelSpatialAudioEngine()

    private var audioEngine: AVAudioEngine?
    private var environmentNode: AVAudioEnvironmentNode?
    private var playerNode: AVAudioPlayerNode?
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    var isSpatialEnabled: Bool = true

    private init() {}

    func prepareIfNeeded() {
        guard isSpatialEnabled, audioEngine == nil else { return }
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) else { return }
        let eng = AVAudioEngine()
        let env = AVAudioEnvironmentNode()
        let player = AVAudioPlayerNode()

        env.listenerPosition = AVAudio3DPoint(x: 0, y: 1.15, z: 0)
        env.distanceAttenuationParameters.referenceDistance = 1.0
        env.distanceAttenuationParameters.maximumDistance = 10.0
        player.renderingAlgorithm = .HRTFHQ

        eng.attach(env)
        eng.attach(player)
        eng.connect(player, to: env, format: fmt)
        eng.connect(env, to: eng.mainMixerNode, format: nil)

        buffers["tipWhistle"] = synthesizeBuffer(format: fmt, duration: 0.085, freqStart: 2350, freqEnd: 3120, gain: 0.22)
        buffers["clashBind"] = synthesizeDualTone(format: fmt, duration: 0.16, f1: 1840, f2: 2760, gain: 0.28)
        buffers["closeThrow"] = synthesizeBuffer(format: fmt, duration: 0.11, freqStart: 165, freqEnd: 92, gain: 0.30)
        buffers["stanceMorph"] = synthesizeDualTone(format: fmt, duration: 0.12, f1: 980, f2: 1470, gain: 0.20)

        do {
            try eng.start()
            audioEngine = eng
            environmentNode = env
            playerNode = player
        } catch {
            audioEngine = nil
        }
    }

    func playSpatialCue(kind: String, pan: Float, distanceMeters: Float = 1.3, volume: Float = 0.85) {
        guard isSpatialEnabled else { return }
        prepareIfNeeded()
        guard let eng = audioEngine, let player = playerNode else { return }
        let key: String
        if kind.contains("Parry") || kind.contains("clash") {
            key = "clashBind"
        } else if kind.contains("Throw") || kind.contains("guardBreak") {
            key = "closeThrow"
        } else if kind.contains("stance") {
            key = "stanceMorph"
        } else {
            key = "tipWhistle"
        }
        guard let buf = buffers[key] else { return }
        if !eng.isRunning {
            try? eng.start()
        }
        let clampedPan = max(-1.0, min(1.0, pan))
        let zDepth = -max(0.65, min(3.2, distanceMeters))
        player.position = AVAudio3DPoint(x: clampedPan * 2.6, y: 1.18, z: zDepth)
        player.volume = max(0.05, min(1.0, volume))
        player.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying {
            player.play()
        }
    }

    private func synthesizeBuffer(format: AVAudioFormat, duration: Double, freqStart: Double, freqEnd: Double, gain: Float) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(44100.0 * duration)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buf.frameLength = frames
        guard let ch = buf.floatChannelData?[0] else { return nil }
        var phase = 0.0
        for i in 0..<Int(frames) {
            let t = Double(i) / Double(frames)
            let freq = freqStart + (freqEnd - freqStart) * t
            phase += (2.0 * Double.pi * freq) / 44100.0
            let env = Float(sin(Double.pi * min(1.0, t * 4.0)) * exp(-3.4 * t))
            ch[i] = Float(sin(phase)) * gain * env
        }
        return buf
    }

    private func synthesizeDualTone(format: AVAudioFormat, duration: Double, f1: Double, f2: Double, gain: Float) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(44100.0 * duration)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buf.frameLength = frames
        guard let ch = buf.floatChannelData?[0] else { return nil }
        for i in 0..<Int(frames) {
            let t = Double(i) / Double(frames)
            let norm = Double(i) / Double(frames)
            let env = Float(exp(-5.0 * norm))
            let s = sin(2.0 * Double.pi * f1 * t) * 0.6 + sin(2.0 * Double.pi * f2 * t) * 0.4
            ch[i] = Float(s) * gain * env
        }
        return buf
    }
}
#else
@MainActor
final class DuelSpatialAudioEngine {
    static let shared = DuelSpatialAudioEngine()
    private init() {}
    func prepareIfNeeded() {}
    func playSpatialCue(kind: String, pan: Float, distanceMeters: Float = 1.3, volume: Float = 0.85) {}
}
#endif
