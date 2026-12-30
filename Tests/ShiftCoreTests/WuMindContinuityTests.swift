import Foundation
import XCTest
@testable import ShiftCore

final class WuMindContinuityTests: XCTestCase {
    func testRecoveryNeverAcceptsConflictingReceiptsOrEmptyValues() {
        func matches(_ receipt: String?, _ workKey: String?, _ shotKey: String?, _ job: String?, _ shotJob: String?) -> Bool {
            WuMindShotSourceMatch.pending(workID: "local", workKey: workKey, workJob: job,
                                          receiptID: receipt, shotKey: shotKey, shotJob: shotJob)
        }
        XCTAssertFalse(matches(nil, " ", "", nil, nil))
        XCTAssertFalse(matches("local", "1", "2", "a", "a"))
        XCTAssertFalse(matches("local", "1", "1", "a", "b"))
        XCTAssertTrue(matches("local", nil, nil, nil, nil))
        XCTAssertTrue(matches("server", "1", "1", nil, nil))
        XCTAssertTrue(matches(nil, nil, nil, "abc", "abc"))
    }

    func testReadingPositionSurvivesRelaunchAndClearsIndependently() throws {
        var positions = WuMindReadingPositions()
        let conversation = UUID(), other = UUID(), first = UUID(), last = UUID()
        positions.record(first, for: conversation)
        positions.record(last, for: other)
        positions.record(last, for: conversation)
        let data = try JSONEncoder().encode(positions)
        var restored = try JSONDecoder().decode(WuMindReadingPositions.self, from: data)
        XCTAssertEqual(restored.anchor(for: conversation), last)
        restored.record(nil, for: conversation)
        XCTAssertNil(restored.anchor(for: conversation))
        XCTAssertEqual(restored.anchor(for: other), last)
        XCTAssertNil(restored.anchor(for: UUID()))
    }

    func testBoundedLocalHistoryEvictsLeastRecentlyReadConversation() {
        var positions = WuMindReadingPositions()
        let ids = (1...129).map { _ in UUID() }
        for id in ids.prefix(128) { positions.record(id, for: id) }
        positions.record(ids[1], for: ids[0])
        positions.record(ids[128], for: ids[128])
        XCTAssertEqual(positions.anchor(for: ids[0]), ids[1])
        XCTAssertNil(positions.anchor(for: ids[1]))
    }
}
