import AVFoundation
import UIKit

/// 用 iPhone 自带的中文语音把「今天，组D」录成提示音文件，作为通知铃声。
/// 系统会在 App 数据目录的 Library/Sounds 里找通知铃声，所以到点时 App 不用运行也能播报。
@MainActor
enum VoiceSound {
    private static let synthesizer = AVSpeechSynthesizer()
    /// 试听用另一个，不会打断正在录的提示音
    private static let previewSynthesizer = AVSpeechSynthesizer()
    private static let prefix = "voice-"

    private static var directory: URL {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 选中的声音（空 = 自动选手机上最好的中文声音）和语速（App 启动、改设置时写进来）
    static var voiceIdentifier = ""
    static var rate: Float = 0.47

    /// 手机上装的中文声音：高级 > 增强 > 标准，同档普通话在前。
    static var chineseVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                if a.language != b.language { return languageRank(a.language) < languageRank(b.language) }
                return a.name < b.name
            }
    }

    private static func languageRank(_ language: String) -> Int {
        switch language {
        case "zh-CN": return 0
        case "zh-TW": return 1
        default: return 2   // 粤语
        }
    }

    /// 自动：最好的普通话声音（不选粤语）
    static var automaticVoice: AVSpeechSynthesisVoice? {
        chineseVoices.first { $0.language != "zh-HK" } ?? AVSpeechSynthesisVoice(language: "zh-CN")
    }

    static var currentVoice: AVSpeechSynthesisVoice? {
        if !voiceIdentifier.isEmpty, let v = AVSpeechSynthesisVoice(identifier: voiceIdentifier) { return v }
        return automaticVoice
    }

    static func qualityText(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "高级"
        case .enhanced: return "增强"
        default: return "标准"
        }
    }

    static func languageText(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.language {
        case "zh-CN": return "普通话"
        case "zh-TW": return "普通话（台湾）"
        case "zh-HK": return "粤语"
        default: return voice.language
        }
    }

    private static func utterance(_ text: String, voice: AVSpeechSynthesisVoice? = nil) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = voice ?? currentVoice
        u.rate = rate
        u.pitchMultiplier = 1.0
        u.preUtteranceDelay = 0.15
        return u
    }

    /// 返回铃声文件名（同样的文字只录一次）；录制失败返回 nil，用默认铃声。
    static func file(for text: String) async -> String? {
        // 换了声音或语速要重新录：文件名里带上它们
        let name = prefix + stableHash(text + "|" + (currentVoice?.identifier ?? "") + "|" + String(rate)) + ".caf"
        let url = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }
        return await render(text, to: url) ? name : nil
    }

    /// 删掉不再使用的旧语音文件。
    static func removeFiles(except keep: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for f in files where f.hasPrefix(prefix) && !keep.contains(f) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(f))
        }
    }

    /// 设置里「试听」。
    static func speakNow(_ text: String, voice: AVSpeechSynthesisVoice? = nil) {
        previewSynthesizer.stopSpeaking(at: .immediate)
        previewSynthesizer.speak(utterance(text, voice: voice))
    }

    private final class Recorder: @unchecked Sendable {
        let lock = NSLock()
        var file: AVAudioFile?
        var done = false
        var continuation: CheckedContinuation<Bool, Never>?

        func finish(_ ok: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            file = nil   // 关闭文件
            continuation?.resume(returning: ok)
        }
    }

    /// 先录到临时文件，录完整了再换成正式文件；录一半失败或超时的不会留下来当铃声。
    private static func render(_ text: String, to finalURL: URL) async -> Bool {
        // 每次录音用自己的临时文件，两次同时录同一句也不会互相覆盖
        let url = finalURL.deletingLastPathComponent().appendingPathComponent("tmp-\(UUID().uuidString)-" + finalURL.lastPathComponent)
        try? FileManager.default.removeItem(at: url)
        let ok = await record(text, to: url)
        guard ok else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        try? FileManager.default.removeItem(at: finalURL)
        do {
            try FileManager.default.moveItem(at: url, to: finalURL)
            return true
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    private static func record(_ text: String, to url: URL) async -> Bool {
        let recorder = Recorder()
        let timeoutSeconds: TimeInterval = UIApplication.shared.applicationState == .background ? 4 : 10
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            recorder.lock.lock()
            recorder.continuation = c
            recorder.lock.unlock()
            synthesizer.write(utterance(text)) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                var shouldFinish: Bool?
                recorder.lock.lock()
                if !recorder.done {
                    if pcm.frameLength == 0 {
                        shouldFinish = recorder.file != nil
                    } else {
                        do {
                            if recorder.file == nil {
                                recorder.file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                                                commonFormat: pcm.format.commonFormat,
                                                                interleaved: pcm.format.isInterleaved)
                            }
                            try recorder.file?.write(from: pcm)
                        } catch {
                            shouldFinish = false
                        }
                    }
                }
                recorder.lock.unlock()
                if let ok = shouldFinish {
                    recorder.finish(ok)
                }
            }
            // 万一系统没有送来结束标记，超时后算失败（用默认铃声），不留半截文件
            DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) {
                recorder.finish(false)
            }
        }
    }

    /// 稳定的文字哈希（FNV-1a），用作文件名。
    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100_0000_01b3
        }
        return String(h, radix: 16)
    }
}
