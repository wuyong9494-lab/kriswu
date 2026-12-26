import Foundation
import XCTest
@testable import ShiftCore

final class WuMindDramaEditPlanTests: XCTestCase {
    private func project() -> WuMindShortDramaProject {
        var project = WuMindShortDramaEngine.sampleVerticalDrama()
        project.globalSubtitlesEnabled = true
        project.shots = Array(project.shots.prefix(1))
        var shot = project.shots[0]
        shot.dialogueBeats = []
        shot.dialogue = "第一句"
        shot.subtitleText = shot.dialogue
        shot.subtitleEnabled = true
        shot.characterID = project.characters[0].id
        shot.preferredAudioMode = .unifiedNeuralDubbing
        project.characters[0].voicePreset = .brightFemale
        var take = WuMindShotTake(takeNumber: 1, engine: .kling, modelID: "test", promptUsed: "",
            revisionNote: "", videoFilename: "native.mp4", durationSeconds: 4, estimatedCostYuan: 1, usedReferenceImage: false)
        take.replaceSound(filename: "dub.mp4", inputs: .init(project: project, shot: shot, cloud: true))
        shot.takes = [take]
        shot.activeTakeID = take.id
        project.shots[0] = shot
        return project
    }

    func testCaptionOnlyUpdatesCuesWithoutChangingAudioOrSource() throws {
        var p = project()
        let manifest = WuMindDramaRenderInputs(p)
        let take = p.shots[0].activeTake
        p.shots[0].editText(dialogue: "第一句", caption: "  译文  ", followsDialogue: false)
        XCTAssertFalse(p.shots[0].requiresSoundUpdate(in: p))
        XCTAssertEqual(p.shots[0].activeTake, take)
        XCTAssertNotEqual(manifest, WuMindDramaRenderInputs(p))
        XCTAssertEqual(WuMindShortDramaEngine.subtitleCues(for: p, segmentTimings: [(0, 0, 3)]).first?.text, "译文")
        p.shots[0].updateSpokenLine("译文")
        var restored = try JSONDecoder().decode(WuMindDramaShot.self, from: JSONEncoder().encode(p.shots[0]))
        restored.updateSpokenLine("第三句")
        XCTAssertEqual(restored.subtitleText, "译文")
        XCTAssertTrue(restored.requiresSoundUpdate(in: p))
        restored.editText(dialogue: restored.dialogue, caption: "", followsDialogue: true)
        XCTAssertEqual(restored.subtitleText, "第三句")
    }

    func testBillingReviewAndInactiveTakesDontInvalidateOutput() {
        var p = project()
        let original = WuMindDramaRenderInputs(p)
        p.actualSpentYuan += 4
        p.shots[0].takes[0].isStarred.toggle()
        p.shots[0].keyframeImageBase64 = "unused"
        p.shots[0].visualPrompt += "note"
        var other = p.shots[0].takes[0]
        other.id = UUID()
        other.videoFilename = "other.mp4"
        p.shots[0].takes.append(other)
        XCTAssertEqual(WuMindDramaRenderInputs(p), original)
        p.shots[0].activeTakeID = other.id
        XCTAssertNotEqual(WuMindDramaRenderInputs(p), original)
    }

    func testDisabledSubtitlesAndNativeAudioIgnoreTextAndVoice() {
        var p = project()
        p.globalSubtitlesEnabled = false
        p.shots[0].preferredAudioMode = .nativeOnly
        let original = WuMindDramaRenderInputs(p)
        p.shots[0].updateSpokenLine("新台词")
        p.characters[0].voicePreset = .deepMale
        XCTAssertEqual(WuMindDramaRenderInputs(p), original)
    }

    func testVoiceChangeOnlyInvalidatesSpokenRoles() throws {
        var p = project()
        XCTAssertFalse(p.shots[0].requiresSoundUpdate(in: p))
        var other = p.characters[0]
        other.id = UUID()
        other.voicePreset = .warmFemale
        p.characters.append(other)
        XCTAssertFalse(p.shots[0].requiresSoundUpdate(in: p))
        p.characters[0].voicePreset = .deepMale
        XCTAssertTrue(p.shots[0].requiresSoundUpdate(in: p))
        var shot = p.shots[0]
        shot.dialogueBeats = [.init(characterID: other.id, speakerName: other.name, text: "说话")]
        shot.updateSpokenLine("改词")
        XCTAssertEqual(shot.dialogueBeats.first?.text, "改词")
        let old = WuMindDramaSoundInputs(project: p, shot: shot, cloud: false)
        shot.dialogueBeats[0].startSeconds = 1
        XCTAssertNotEqual(old, WuMindDramaSoundInputs(project: p, shot: shot, cloud: false))
    }

    func testReversibleSoundVersionSurvivesReloadAndProtectsOriginal() throws {
        var p = project()
        let updated = WuMindDramaSoundInputs(project: p, shot: p.shots[0], cloud: false)
        p.shots[0].takes[0].replaceSound(filename: "second.mp4", inputs: updated)
        XCTAssertEqual(p.referencedMedia, ["native.mp4", "dub.mp4", "second.mp4"])
        var take = try JSONDecoder().decode(WuMindShotTake.self, from: JSONEncoder().encode(p.shots[0].takes[0]))
        take.swapPreviousSound()
        XCTAssertEqual(take.videoFilename, "dub.mp4")
        XCTAssertEqual(take.soundInputs?.cloud, true)
        take.swapPreviousSound()
        XCTAssertEqual(take.videoFilename, "second.mp4")
        XCTAssertEqual(take.originalVideoFilename, "native.mp4")
    }

    func testUndoCannotEraseSpendOrResurrectSubmittedJob() throws {
        var p = project()
        var old = p
        old.shots[0].pendingGatewayJobID = "old"
        old.shots[0].pendingIdempotencyKey = "original"
        p.budgetCapYuan = 45
        p.actualSpentYuan = 40
        p.totalGenerations = 7
        p.singleShotReshoots = 2
        let restored = try XCTUnwrap(p.restoringContent(from: old))
        XCTAssertFalse(restored.shots[0].hasPendingVideo)
        XCTAssertEqual(restored.budgetCapYuan, 45)
        XCTAssertEqual(restored.actualSpentYuan, 40)
        XCTAssertEqual(restored.totalGenerations, 7)
        XCTAssertEqual(restored.singleShotReshoots, 2)
        p.shots[0].pendingIdempotencyKey = "unknown"
        XCTAssertNil(p.restoringContent(from: old))
        XCTAssertNil(project().restoringContent(from: old))
    }

    func testArchiveIsAtomicAndDoesNotConsumeSourceOnFailure() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("original.mp4")
        try Data().write(to: source)
        XCTAssertThrowsError(try WuMindDramaMovieArchive.copy(from: source, into: folder))
        let bytes = Data(repeating: 42, count: 4_194_305)
        try bytes.write(to: source)
        XCTAssertThrowsError(try WuMindDramaMovieArchive.copy(from: source, into: folder.appendingPathComponent("absent")))
        let first = try WuMindDramaMovieArchive.copy(from: source, into: folder)
        let second = try WuMindDramaMovieArchive.copy(from: source, into: folder)
        XCTAssertNotEqual(first.url, second.url)
        XCTAssertEqual(first.bytes, bytes.count)
        XCTAssertEqual(try Data(contentsOf: second.url), bytes)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).count, 3)
    }

    func testArchiveRechecksOverwrittenFileAndRejectsReplacedSymlink() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("export.mp4")
        try Data([1]).write(to: source)
        _ = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        let updated = Data([2, 3, 4])
        try updated.write(to: source, options: .atomic)
        let archive = try WuMindDramaMovieArchive.copy(from: source, into: folder)
        XCTAssertEqual(archive.bytes, updated.count)
        XCTAssertEqual(try Data(contentsOf: archive.url), updated)

        try Data().write(to: source)
        XCTAssertThrowsError(try WuMindDramaMovieArchive.copy(from: source, into: folder))
        try manager.removeItem(at: source)
        try manager.createSymbolicLink(at: source, withDestinationURL: archive.url)
        XCTAssertThrowsError(try WuMindDramaMovieArchive.copy(from: source, into: folder))
        XCTAssertEqual(try Data(contentsOf: archive.url), updated)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).count, 2)
    }
}
