import Foundation
#if canImport(AVFoundation) && os(iOS)
import AVFoundation

/// Unified spatial audio facade: routes spatial cues through `DuelOriginalSound.shared`'s
/// single 14-voice stereo-panned `AVAudioEngine` + stage-matched reverb bus (zero competing
/// `AVAudioEngine` instances and zero synthetic sine-wave beeps over martial SFX).
@MainActor
final class DuelSpatialAudioEngine {
    static let shared = DuelSpatialAudioEngine()
    var isSpatialEnabled: Bool = true

    private init() {}

    func prepareIfNeeded() {
        // Unified under DuelOriginalSound.shared — nothing extra to spin up.
    }

    func playSpatialCue(kind: String, pan: Float, distanceMeters: Float = 1.3, volume: Float = 0.85) {
        guard isSpatialEnabled else { return }
        // Only emit when invoked directly for spatial-only cues (non-PCM raw names);
        // standard DuelOriginalAudioPCM cues already play panned via DuelOriginalSound.shared.
        guard DuelOriginalAudioPCM.Cue(rawValue: kind) == nil else { return }
        let atten = max(0.35, min(1.0, 1.35 / max(0.85, distanceMeters)))
        let scaledVol = max(0.08, min(0.95, volume * atten))
        if kind.contains("stance") {
            DuelOriginalSound.shared.play(.lightForm, volume: scaledVol * 0.72, pan: pan, pitchScale: 1.12)
        } else if kind.contains("clash") {
            DuelOriginalSound.shared.play(.bladeClashGrind, volume: scaledVol * 0.80, pan: pan, pitchScale: 1.08)
        }
    }
}
#else
@MainActor
final class DuelSpatialAudioEngine {
    static let shared = DuelSpatialAudioEngine()
    var isSpatialEnabled: Bool = true
    private init() {}
    func prepareIfNeeded() {}
    func playSpatialCue(kind: String, pan: Float, distanceMeters: Float = 1.3, volume: Float = 0.85) {}
}
#endif
