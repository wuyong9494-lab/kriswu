import Foundation

/// Only spoken content affects a voice track. Captions and visual notes are intentionally absent.
public struct WuMindDramaSoundInputs: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        let text: String
        let voice: WuMindDramaVoicePreset
        let emotion: String
        let start: Double
        let end: Double
    }
    public let lines: [Line]
    public let cloud: Bool

    public init(project: WuMindShortDramaProject, shot: WuMindDramaShot, cloud: Bool) {
        self.cloud = cloud
        let fallback = project.character(for: shot)?.voicePreset ?? .narrator
        let beats = shot.dialogueBeats.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if beats.isEmpty {
            let text = shot.dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
            lines = text.isEmpty ? [] : [Line(text: text, voice: fallback, emotion: shot.emotionTone, start: 0, end: 0)]
        } else {
            lines = beats.sorted { $0.startSeconds < $1.startSeconds }.map { beat in
                let tone = beat.emotionTone.trimmingCharacters(in: .whitespacesAndNewlines)
                return Line(text: beat.text.trimmingCharacters(in: .whitespacesAndNewlines),
                            voice: Self.voice(for: beat, characters: project.characters, fallback: fallback),
                            emotion: tone.isEmpty ? shot.emotionTone : tone, start: beat.startSeconds, end: beat.endSeconds)
            }
        }
    }

    public static func voice(for beat: WuMindDialogueBeat, characters: [WuMindDramaCharacter],
                             fallback: WuMindDramaVoicePreset) -> WuMindDramaVoicePreset {
        let name = beat.speakerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let speaker = characters.first(where: { $0.id == beat.characterID }) ??
            characters.first(where: { !name.isEmpty && ($0.name == name || $0.name.contains(name) || name.contains($0.name)) })
        else { return fallback }
        return WuMindShortDramaEngine.resolveVoicePreset(raw: speaker.voicePreset.rawValue, name: speaker.name,
            roleSummary: speaker.roleSummary, appearanceTag: speaker.appearanceTag)
    }
}

public struct WuMindDramaSoundVersion: Codable, Equatable, Sendable {
    public let filename: String
    public let dubbed: Bool
    public let inputs: WuMindDramaSoundInputs?
}

public extension WuMindShotTake {
    var mediaFilenames: Set<String> {
        Set([videoFilename, originalVideoFilename, previousSound?.filename].compactMap { $0 })
    }

    mutating func replaceSound(filename: String, inputs: WuMindDramaSoundInputs?) {
        guard filename != videoFilename else { return }
        previousSound = .init(filename: videoFilename, dubbed: hasDubbedAudio, inputs: soundInputs)
        if originalVideoFilename == nil { originalVideoFilename = videoFilename }
        videoFilename = filename
        hasDubbedAudio = inputs != nil
        soundInputs = inputs
    }

    mutating func swapPreviousSound() {
        guard let old = previousSound else { return }
        previousSound = .init(filename: videoFilename, dubbed: hasDubbedAudio, inputs: soundInputs)
        videoFilename = old.filename
        soundInputs = old.inputs
        hasDubbedAudio = old.dubbed
    }
}

/// Small render manifest. An account refresh, background QA, an unused take or a star
/// does not alter the movie. No stills, scripts, prompts or base64 payloads are copied.
public struct WuMindDramaRenderInputs: Equatable, Sendable {
    private struct Segment: Equatable, Sendable {
        let id: UUID
        let take: UUID?
        let filename: String?
        let original: String?
        let start: Double
        let end: Double
        let duration: Double
        let customTrim: Bool
        let transition: WuMindDramaTransitionStyle?
        let caption: String?
        let speaker: String?
        let mode: WuMindDramaAudioMode
        let sound: WuMindDramaSoundInputs?
        let dubbed: Bool
        let voiceover: Bool
        let framing: WuMindDramaCameraFraming
        let movement: String
    }
    private let id: UUID
    private let title: String
    private let duration: Int
    private let resolution: WuMindDramaResolution
    private let aspect: WuMindDramaAspectRatio
    private let preset: WuMindDramaExportPreset
    private let grade: WuMindPostGradePreset
    private let style: WuMindDirectorCutStyle
    private let motion: Bool
    private let transition: WuMindDramaTransitionStyle
    private let subtitles: WuMindDramaSubtitleStyle?
    private let voiceover: Bool
    private let background: WuMindDramaBGMPreset
    private let musicFile: String?
    private let volume: Double
    private let duck: Bool
    private let segments: [Segment]

    public init(_ project: WuMindShortDramaProject) {
        id = project.id
        title = project.title
        duration = project.targetDurationSeconds
        resolution = project.resolution
        aspect = project.aspectRatio
        preset = project.exportPreset
        grade = project.postGradePreset
        style = project.activeDirectorCutStyle
        motion = project.kenBurnsEnabled
        transition = project.transitionStyle
        subtitles = project.globalSubtitlesEnabled ? project.subtitleStyle : nil
        voiceover = project.globalVoiceoverEnabled
        background = project.bgmTrackPreset
        musicFile = project.bgmCustomFilename
        volume = project.bgmVolume
        duck = project.bgmAutoDucking
        segments = project.shots.map { shot in
            let clip = shot.activeTake
            let caption = project.globalSubtitlesEnabled && shot.subtitleEnabled ? shot.subtitleText : nil
            let mode = shot.preferredAudioMode ?? project.audioMode
            let sound = mode == .nativeOnly ? nil : WuMindDramaSoundInputs(project: project, shot: shot, cloud: false)
            return Segment(id: shot.id, take: clip?.id, filename: clip?.videoFilename, original: clip?.originalVideoFilename,
                start: shot.trimStartSeconds, end: shot.trimEndSeconds, duration: shot.durationSeconds, customTrim: shot.userDidCustomTrim,
                transition: shot.transitionToNext, caption: caption,
                speaker: caption == nil ? nil : project.character(for: shot)?.name,
                mode: mode, sound: sound, dubbed: clip?.hasDubbedAudio == true,
                voiceover: shot.voiceoverEnabled, framing: shot.cameraFraming, movement: shot.cameraMovement)
        }
    }
}

public extension WuMindShortDramaProject {
    /// Edits are reversible, billing and network state are not. Never resurrect an old submission.
    func restoringContent(from snapshot: Self) -> Self? {
        guard id == snapshot.id, !shots.contains(where: \.hasPendingVideo) else { return nil }
        var restored = snapshot
        restored.snapshots = snapshots
        restored.actualSpentYuan = actualSpentYuan
        restored.budgetCapYuan = budgetCapYuan
        restored.totalGenerations = totalGenerations
        restored.singleShotReshoots = singleShotReshoots
        restored.estimatedTotalCostYuan = estimatedTotalCostYuan
        for i in restored.shots.indices {
            restored.shots[i].clearPendingVideo()
        }
        restored.updatedAt = Date()
        return restored
    }

    var referencedMedia: Set<String> {
        var referenced = Set(shots.flatMap(\.takes).flatMap(\.mediaFilenames))
        if let bgmCustomFilename { referenced.insert(bgmCustomFilename) }
        return referenced
    }
}

public extension WuMindDramaShot {
    var followsDialogue: Bool { independentCaption.map { !$0 } ?? (subtitleText == dialogue) }

    mutating func updateSpokenLine(_ text: String) {
        editText(dialogue: text, caption: subtitleText, followsDialogue: followsDialogue)
    }

    /// A caption can follow the dialogue, or remain independent while dialogue changes.
    mutating func editText(dialogue newDialogue: String, caption: String, followsDialogue: Bool) {
        let cleaned = newDialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned != dialogue {
            if dialogueBeats.count == 1 { dialogueBeats[0].text = cleaned }
            dialogue = cleaned
            qaReport = nil
        }
        independentCaption = followsDialogue ? nil : true
        subtitleText = followsDialogue ? cleaned : caption.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func requiresSoundUpdate(in project: WuMindShortDramaProject) -> Bool {
        guard let take = activeTake, take.hasDubbedAudio, let inputs = take.soundInputs else { return false }
        return inputs != WuMindDramaSoundInputs(project: project, shot: self, cloud: inputs.cloud)
    }
}
