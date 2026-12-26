import Foundation
import XCTest
@testable import ShiftReminder

/// Exercise the same system archive provider used by the share sheet. No account or network.
final class YongEditingPackageTests: XCTestCase {
    func testEditingArchiveIncludesCurrentMediaTimelineAndCaptions() throws {
        let files = FileManager.default
        let media = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: media) }

        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "wumind-footage-fixture", withExtension: "mp4"))
        let original = try Data(contentsOf: fixture)
        let source = media.appendingPathComponent("first.mp4")
        try original.write(to: source)
        try Data([1, 2]).write(to: media.appendingPathComponent("unselected.mp4"))
        var project = WuMindShortDramaEngine.sampleVerticalDrama()
        var shot = try XCTUnwrap(project.shots.first)
        let take = WuMindShotTake(takeNumber: 1, engine: .seedance, modelID: "offline", promptUsed: "",
                                  revisionNote: "", videoFilename: source.lastPathComponent, durationSeconds: 3,
                                  estimatedCostYuan: 0, usedReferenceImage: false)
        shot.takes = [take]
        shot.activeTakeID = take.id
        shot.subtitleEnabled = true
        shot.subtitleText = "字幕核对"
        project.globalSubtitlesEnabled = true
        project.shots = [shot]
        let zip = try WuMindShortDramaStore.compressedTimeline(project, media: media)
        defer { try? files.removeItem(at: zip) }
        XCTAssertEqual(zip.pathExtension, "zip")
        XCTAssertFalse(zip.hasDirectoryPath)
        let data = try Data(contentsOf: zip)
        let entries = try XCTUnwrap(XLSXReader.unzip(data) { !$0.hasSuffix("/") && !$0.hasPrefix("__MACOSX/") })
        let path = try XCTUnwrap(entries.keys.first { ($0 as NSString).lastPathComponent == "project.fcpxml" })
        let folder = String(path.dropLast("project.fcpxml".count))
        let xml = String(decoding: try XCTUnwrap(entries[path]), as: UTF8.self)
        XCTAssertTrue(xml.contains("src=\"media/shot_1.mp4\""))
        XCTAssertEqual(entries[folder + "media/shot_1.mp4"], original)
        XCTAssertFalse(entries.keys.contains { $0.hasSuffix("unselected.mp4") })
        let captions = try XCTUnwrap(entries[folder + "subtitles.srt"])
        XCTAssertTrue(String(decoding: captions, as: UTF8.self).contains("字幕核对"))
        let timeline = try XCTUnwrap(entries[folder + "timeline_manifest.json"])
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: timeline) as? [String: Any])
        let clips = try XCTUnwrap(manifest["clips"] as? [[String: Any]])
        XCTAssertEqual(clips.first?["fileName"] as? String, "shot_1.mp4")
        XCTAssertEqual(try Data(contentsOf: source), original)
        try files.removeItem(at: source)
        XCTAssertThrowsError(try WuMindShortDramaStore.compressedTimeline(project, media: media))
        XCTAssertEqual(try Data(contentsOf: zip), data)
    }
}
