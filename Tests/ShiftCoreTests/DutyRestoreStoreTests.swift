import XCTest
@testable import ShiftCore

final class DutyRestoreStoreTests: XCTestCase {
    func testInterruptedRestoreAndCorruptFilesKeepPriorGeneration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = DutyRestoreStore(root: root)
        func files(_ n: Int) -> [String: Data] {
            Dictionary(uniqueKeysWithValues: DutyRestoreStore.files.map { ($0, Data("[\(n)]".utf8)) })
        }
        XCTAssertEqual(try disk.current(), root)
        XCTAssertThrowsError(try disk.install([:]))
        let old = try disk.install(files(1))
        var broken = files(2)
        broken["roster.json"] = Data("truncated".utf8)
        XCTAssertThrowsError(try disk.install(broken))
        XCTAssertThrowsError(try disk.install(files(2)) { throw CocoaError(.fileWriteOutOfSpace) })
        let reopened = DutyRestoreStore(root: root)
        XCTAssertEqual(try reopened.current(), old)
        let fresh = try reopened.install(files(3))
        for name in DutyRestoreStore.files {
            XCTAssertEqual(try Data(contentsOf: old.appendingPathComponent(name)), files(1)[name])
            XCTAssertEqual(try Data(contentsOf: fresh.appendingPathComponent(name)), files(3)[name])
        }
        XCTAssertNotEqual(old, fresh)
        XCTAssertEqual(try disk.current(), fresh)
        try FileManager.default.removeItem(at: fresh.appendingPathComponent("state.json"))
        XCTAssertThrowsError(try disk.current())
        XCTAssertThrowsError(try disk.install(files(4)))
    }
}
