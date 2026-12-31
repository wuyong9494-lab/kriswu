import XCTest
@testable import ShiftCore

final class DutyMonitorTests: XCTestCase {
    typealias M = DutyMonitor
    private let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 00:00 UTC
    private var ledger = M.Ledger()

    private func event(_ id: String = "device-1", revision: Int = 1, level: M.Level = .warning,
                       state: M.State = .active, at seconds: Double = 0, code: String = "TEMP_HIGH") -> M.Event {
        M.Event(id: id, revision: revision, level: level, state: state, occurredAt: now.addingTimeInterval(seconds), code: code)
    }

    private func packet(_ events: [M.Event], at seconds: Double = 0) -> M.Packet {
        M.Packet(version: 1, generatedAt: now.addingTimeInterval(seconds), events: events)
    }

    private func feed(_ events: [M.Event], at seconds: Double = 0) throws -> [M.Event] {
        try M.consume(packet(events, at: seconds), ledger: &ledger, now: now.addingTimeInterval(seconds))
    }

    private func json(generated: String = "2026-01-01T00:00:00Z",
                      occurred: String = "2025-12-31T23:59:59Z") -> String {
        """
        {"version":1,"generatedAt":"\(generated)","events":[
        {"id":"device-1","revision":1,"level":"warning","state":"active","occurredAt":"\(occurred)","code":"TEMP_HIGH"}]}
        """
    }

    func testWireFormatUTCOffsetAndFractions() throws {
        let parsed = try M.parse(Data(json().utf8), now: now)
        XCTAssertEqual(parsed, packet([event(at: -1)]))
        let fractional = json(generated: "2026-01-01T08:00:00.125+08:00", occurred: "2025-12-31T19:00:00.001-05:00")
        let result = try M.parse(Data(fractional.utf8), now: now)
        XCTAssertEqual(result.generatedAt.timeIntervalSince(now), 0.125, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(result.events.first).occurredAt.timeIntervalSince(now), 0.001, accuracy: 0.000001)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        XCTAssertEqual(try M.parse(encoder.encode(parsed), now: now), parsed)
        XCTAssertTrue(try M.parse(encoder.encode(packet([])), now: now).events.isEmpty)
    }

    func testInvalidWireCalendarAndZoneAreRejected() {
        for value in ["2026-01-01T00:00:00", "2026-01-01T00:00:00.", "2025-12-31T24:00:00Z",
                      "2026-01-01T00:00:00.1234567890Z", "2026-01-01T00:00:00+15:00",
                      "2026-01-01T00:00:00+00:60", "2026-01-01T00:00:00TZ", "2026-01-01T00:00:00.Z"] {
            XCTAssertThrowsError(try M.parse(Data(json(generated: value).utf8), now: now))
        }
        let invalid = "2026-02-29T00:00:00Z"
        XCTAssertThrowsError(try M.parse(Data(json(generated: invalid, occurred: invalid).utf8), now: now.addingTimeInterval(59 * 86400)))
    }

    func testStrictPayloadAndLimits() {
        let base = json()
        for source in ["", "[]", "{", base.replacingOccurrences(of: "\"version\":1", with: "\"version\":2"),
                       base.replacingOccurrences(of: "\"version\":1", with: "\"version\":true"),
                       base.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"source\":0"),
                       base.replacingOccurrences(of: "\"code\":", with: "\"message\":\"text\",\"code\":"),
                       base.replacingOccurrences(of: "warning", with: "custom"),
                       base.replacingOccurrences(of: "active", with: "offline"),
                       base.replacingOccurrences(of: "device-1", with: "device 1")] {
            XCTAssertThrowsError(try M.parse(Data(source.utf8), now: now))
        }
        XCTAssertThrowsError(try M.parse(Data(repeating: 0x20, count: M.maximumBytes + 1), now: now))
        XCTAssertThrowsError(try feed(Array(repeating: event(), count: M.maximumEvents + 1)))
        XCTAssertEqual(ledger, M.Ledger())
    }

    func testUntrustedTokensAndNonpositiveRevisionsRejected() throws {
        for invalid in ["", "_abc", ".x", "line\nbreak", "指令", "a/b", "x@", "A\u{0}B", "a🙂"] {
            XCTAssertThrowsError(try feed([event(invalid)]))
            XCTAssertThrowsError(try feed([event(code: invalid)]))
        }
        XCTAssertThrowsError(try feed([event(String(repeating: "x", count: 65))]))
        XCTAssertThrowsError(try feed([event(code: String(repeating: "X", count: 49))]))
        for revision in [-1, 0, Int.max] { XCTAssertThrowsError(try feed([event(revision: revision)])) }
        XCTAssertEqual(try feed([event("A.B:1_probe-2")]).count, 1)
    }

    func testGenerationAndFiveMinuteWindowBoundariesRecheckedAtConsumption() throws {
        XCTAssertThrowsError(try M.consume(packet([], at: -61), ledger: &ledger, now: now))
        XCTAssertThrowsError(try M.consume(packet([], at: 5.01), ledger: &ledger, now: now))
        XCTAssertThrowsError(try feed([event(at: -300.01)]))
        XCTAssertThrowsError(try feed([event(at: 0.01)]))
        let parsed = try M.parse(Data(json().utf8), now: now)
        XCTAssertThrowsError(try M.consume(parsed, ledger: &ledger, now: now.addingTimeInterval(61)))
        XCTAssertEqual(ledger, M.Ledger())
        XCTAssertTrue(try M.consume(packet([event(at: -310)], at: -60), ledger: &ledger, now: now).isEmpty)
        XCTAssertEqual(try feed([event(at: -300)]).count, 1)
        XCTAssertTrue(try M.consume(packet([], at: 5), ledger: &ledger, now: now).isEmpty)
    }

    func testUnorderedDuplicateBatchOnlyReportsLatestTransition() throws {
        let initial = event()
        let updated = event(revision: 2, level: .critical)
        XCTAssertEqual(try feed([updated, initial, updated]), [updated])
        XCTAssertTrue(try feed([updated, initial], at: 1).isEmpty)
        XCTAssertTrue(try feed([event(revision: 3, level: .critical)], at: 2).isEmpty)
        XCTAssertEqual(try feed([event(revision: 4, state: .recovered)], at: 3).count, 1)
        XCTAssertTrue(try feed([event(revision: 5, state: .recovered)], at: 4).isEmpty)
        XCTAssertEqual(try feed([event(revision: 6)], at: 5).count, 1)
    }

    func testSilenceAndUnseenRecoveryNeverCloseAnIncident() throws {
        XCTAssertTrue(try feed([event("orphan", state: .recovered)]).isEmpty)
        XCTAssertTrue(try feed([event("hidden"), event("hidden", revision: 2, state: .recovered)]).isEmpty)
        XCTAssertEqual(try feed([event()]).count, 1)
        XCTAssertTrue(try feed([], at: 301).isEmpty)
        XCTAssertTrue(try feed([], at: 600).isEmpty)
        let recovery = event(revision: 2, state: .recovered, at: 601)
        XCTAssertEqual(try feed([recovery], at: 601), [recovery])
        XCTAssertTrue(try feed([], at: 86_999).isEmpty)
        XCTAssertTrue(try feed([event(revision: 3, state: .recovered, at: 87_000)], at: 87_000).isEmpty)
    }

    func testReplayConflictAndLateResponsesCannotChangeLedger() throws {
        _ = try feed([event(at: -1)])
        let original = ledger
        XCTAssertThrowsError(try feed([event("other", at: -2)], at: -1))
        XCTAssertThrowsError(try feed([event("other"), event(level: .critical)], at: 1))
        XCTAssertThrowsError(try feed([event(revision: 2, at: -2)], at: 2))
        XCTAssertThrowsError(try feed([event(revision: 2, code: "CHANGED")], at: 3))
        XCTAssertThrowsError(try feed([event("other"), event("other", state: .recovered)], at: 4))
        XCTAssertThrowsError(try feed([event("other"), event("other", revision: 2, at: -1)], at: 5))
        XCTAssertEqual(ledger, original)
        XCTAssertEqual(try feed([event(revision: 2, level: .critical)], at: 6).count, 1)
        XCTAssertTrue(try feed([event()], at: 7).isEmpty)
    }

    func testThrottleSurvivesRelaunchDoesNotDrainStaleQueue() throws {
        let warnings = (0..<10).map { event("warning-\($0)") }
        let critical = event("critical-1", level: .critical)
        let rows = warnings + [critical]
        let first = try feed(rows)
        XCTAssertEqual(first.count, 4)
        XCTAssertEqual(first.first, critical)
        XCTAssertTrue(try feed(rows).isEmpty)
        ledger = try JSONDecoder().decode(M.Ledger.self, from: JSONEncoder().encode(ledger))
        let next = try feed(rows, at: 1)
        XCTAssertEqual(next.count, 4)
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: Set(next.map(\.id))))
        XCTAssertTrue(try feed(rows, at: 59).isEmpty)
        XCTAssertTrue(try feed([], at: 60).isEmpty)
        XCTAssertEqual(try feed(rows, at: 61).count, 3)
        XCTAssertTrue(try feed(rows, at: 62).isEmpty)
    }

    func testThrottledActiveDoesNotCreateOrphanedRecovery() throws {
        let batch = (0..<5).map { event("A\($0)") }
        XCTAssertEqual(try feed(batch).map(\.id), ["A0", "A1", "A2", "A3"])
        XCTAssertTrue(try feed([event("A4", revision: 2, state: .recovered)], at: 1).isEmpty)
    }

    func testPerAccountLedgerIsolationAndBoundedActiveIDs() throws {
        let batch = packet([event()])
        var other = M.Ledger()
        XCTAssertEqual(try M.consume(batch, ledger: &ledger, now: now).count, 1)
        XCTAssertEqual(try M.consume(batch, ledger: &other, now: now).count, 1)
        for group in 0..<31 {
            _ = try feed((0..<128).map { event("sensor-\(group)-\($0)") })
        }
        let prior = ledger
        XCTAssertThrowsError(try feed((0..<128).map { event("overflow-\($0)") }))
        XCTAssertEqual(ledger, prior)
    }
}
