import XCTest
@testable import ShiftCore

final class DutyDeviceTransferTests: XCTestCase {
    typealias Transfer = DutyDeviceTransfer
    private let day = DayKey(year: 2027, month: 1, day: 1)
    private var now: Date { day.date(calendar: .dayMath, hour: 12) }
    private func snapshot(_ items: [String], done: [String] = [], scope: String = "me") throws -> Transfer.Snapshot {
        let group = Transfer.group
        return try Transfer.capture(scope: scope, tasks: [day.description: items, "2026-12-01": ["expired"], "2027-01-02": ["future"]],
                                    checks: ["\(day)|\(group)": done.map { TaskList.stableKey(group: group, item: $0) }], now: now)
    }
    func testChecksAndBoundary() throws {
        let local = try snapshot(["A", "B", "C"], done: ["B"])
        XCTAssertEqual(local.items.map(\.done), [false, true, false])
        XCTAssertEqual(try JSONDecoder().decode(Transfer.Snapshot.self, from: JSONEncoder().encode(local)), local)
        XCTAssertTrue(try Transfer.preview(local: local, remote: snapshot([]), now: now).isEmpty)
        XCTAssertTrue(try Transfer.preview(local: local, remote: local, now: now).isEmpty)
    }
    func testConflictsAndSelectiveApproval() throws {
        let source = try snapshot(["A", "B", "D"], done: ["A", "D"])
        let local = try snapshot(["A", "B", "C"], done: ["B"])
        let changes = try Transfer.preview(local: local, remote: source, now: now)
        XCTAssertEqual(changes.map(\.previous), [false, true, nil])
        let ids: Set<String> = [changes[2].id]
        let result = try Transfer.selected(ids, reviewed: changes, local: local, remote: source, now: now)
        XCTAssertEqual(result.map(\.text), ["D"])
        XCTAssertThrowsError(try Transfer.selected(ids, reviewed: changes, local: source, remote: source, now: now))
        XCTAssertThrowsError(try Transfer.selected(["unknown"], reviewed: changes, local: local, remote: source, now: now))
    }
    func testRejectsCollisionStaleAndOtherAccount() throws {
        let local = try snapshot(["A B"])
        XCTAssertThrowsError(try snapshot(["AB", "ab"]))
        XCTAssertThrowsError(try Transfer.preview(local: local, remote: snapshot(["ab"]), now: now))
        XCTAssertThrowsError(try Transfer.preview(local: local, remote: snapshot(["private"], scope: "different"), now: now))
        XCTAssertThrowsError(try Transfer.preview(local: local, remote: local, now: now.addingTimeInterval(-600)))
        XCTAssertThrowsError(try Transfer.preview(local: local, remote: local, now: now.addingTimeInterval(16 * 86400)))
        XCTAssertThrowsError(try snapshot([" "]))
        XCTAssertThrowsError(try snapshot([String(repeating: "a", count: 4097)]))
    }
    #if canImport(CryptoKit)
    func testSecureFiles() throws {
        let input = Data("private".utf8)
        let x = try DutySealedFile.checklist.seal(input)
        let other = try DutySealedFile.checklist.seal(input)
        XCTAssertNotEqual(x.bytes, other.bytes)
        XCTAssertEqual(try DutySealedFile.checklist.open(x.bytes, code: x.code), input)
        XCTAssertThrowsError(try DutySealedFile.backup.open(x.bytes, code: x.code))
        XCTAssertThrowsError(try DutySealedFile.checklist.open(x.bytes, code: other.code))
        var damaged = x.bytes
        damaged[damaged.count - 1] ^= 1
        XCTAssertThrowsError(try DutySealedFile.checklist.open(damaged, code: x.code))
    }
    #endif
}
