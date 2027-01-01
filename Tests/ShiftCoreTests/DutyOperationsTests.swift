import Foundation
import XCTest
@testable import ShiftCore

final class DutyOperationsTests: XCTestCase {
    private typealias Feed = DutyOperations
    private typealias Object = [String: Any]
    private let now = Date(timeIntervalSince1970: 1_767_225_600)

    private func at(_ seconds: Double) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds))
    }
    private func row(_ id: String, _ fields: Object, revision: Int = 1, change: Double = -15) -> Object {
        var values: Object = ["id": id, "revision": revision, "changedAt": at(change)]
        values.merge(fields) { _, new in new }
        return values
    }
    private func pass(_ id: String) -> Object {
        row(id, ["satellite": "样例", "station":"A", "orbit":"7", "start":at(-300), "end":at(120)])
    }
    private func source(_ rows: [Object], _ seconds: Double = 0, complete: Bool = true) -> Object {
        ["rows": rows, "asOf": at(seconds), "complete": complete]
    }
    private func alarm(_ state: String = "active", _ revision: Int = 1, _ change: Double = -15) -> Object {
        row("evt", ["code":"PRIVATE", "firstAt":at(-300), "passID":"P", "level":"critical", "state":state],
            revision: revision, change: change)
    }
    private func packet(_ fields: Object, previous: Feed.Snapshot? = nil, sec: Double = 0) throws -> Feed.Snapshot {
        var root: Object = ["version": 2, "shiftID":"night", "startsAt":at(-1200), "endsAt":at(3600),
                            "generatedAt":at(sec)]
        root.merge(fields) { _, new in new }
        return try Feed.parse(JSONSerialization.data(withJSONObject:root), now: now.addingTimeInterval(sec), previous:previous)
    }

    func testNoChannelNoSnapshotAndNoExtraFreeText() {
        XCTAssertThrowsError(try packet(["passes":source([pass("P")])]))
        XCTAssertThrowsError(try packet(["telemetry":NSNull()]))
        XCTAssertThrowsError(try packet(["telemetry":source([alarm()]),"extra":"unexpected"]))
        XCTAssertThrowsError(try packet(["telemetry":source([alarm().merging(["notes":"sensitive"]) { _, new in new }])]))
        XCTAssertThrowsError(try packet(["telemetry":source([alarm().merging(["code":"https://sample"]) { _, new in new }])]))
        XCTAssertThrowsError(try packet(["telemetry":source([alarm()]),"generatedAt":at(-70)]))
        XCTAssertThrowsError(try packet(["telemetry":source([alarm()]),"startsAt":at(30)]))
        XCTAssertThrowsError(try Feed.parse(Data(repeating: 0, count: 65_537), now:now))
    }
    func testSeparateSourceTimesAndNoGuessingFromSilence() throws {
        let data = try packet(["telemetry":source([alarm("active",1,-121)],-121), "returns":source([]),
                               "production":source([],complete:false)])
        XCTAssertNil(data.total(.telemetry, now: now))
        XCTAssertNil(data.total(.production, now: now))
        XCTAssertNil(data.total(.uplinks, now: now))
        XCTAssertEqual(data.total(.returns, now:now), 0)
        XCTAssertNil(data.total(.returns, now:now.addingTimeInterval(121)))
        XCTAssertEqual(data.unlinked(.telemetry).count,1)
        XCTAssertEqual(data.channels,[.telemetry,.production,.returns])
        var ledger = DutyMonitor.Ledger()
        XCTAssertNil(try data.announcements(now:now,ledger:&ledger))
    }
    func testNoDisappearingAlertsNoDowngradeAndNoUnauthorizedChannelCache() throws {
        let old = try packet(["telemetry":source([alarm("active",2)]), "returns":source([])])
        let blank = try packet(["telemetry":source([],1)], previous:old, sec:1)
        XCTAssertNil(blank.returns)
        XCTAssertEqual(blank.telemetry?.rows.count,1)
        XCTAssertNil(blank.total(.telemetry,now:now))
        let late = try packet(["telemetry":source([alarm()],2)], previous:blank, sec:2)
        XCTAssertEqual(late.telemetry?.rows.first?.revision,2)
        XCTAssertNil(late.total(.telemetry,now:now))
        let older = try packet(["telemetry":source([alarm("recovered",3)],-1)], previous:old, sec:1)
        XCTAssertEqual(older.telemetry?.rows.first?.state,.active)
        XCTAssertThrowsError(try packet(["telemetry":source([alarm("recovered",2)])],previous:old))
        XCTAssertThrowsError(try packet(["telemetry":source([alarm()])],previous:late,sec:1))
    }
    func testOfficialShiftRolloverAndStaleReference() throws {
        let old = try packet(["telemetry":source([alarm()])])
        XCTAssertNil(old.total(.telemetry,now:now.addingTimeInterval(3600)))
        XCTAssertThrowsError(try packet(["shiftID":"overlap","telemetry":source([])],previous:old))
        let next = try packet(["shiftID":"day","startsAt":at(3600),"endsAt":at(7000),"telemetry":source([],3600)],
                              previous:old, sec:3601)
        XCTAssertEqual(next.telemetry?.rows.count,0)
    }
    func testSeverityAndRecoveryAnnouncementsAreDeduplicatedAndPrivate() throws {
        var ledger = DutyMonitor.Ledger()
        let data = try packet(["telemetry":source([alarm("active",2),alarm(),alarm("active",2)])])
        let message = try XCTUnwrap(data.announcements(now:now,ledger:&ledger))
        XCTAssertFalse(message.contains("PRIVATE"))
        XCTAssertTrue(message.contains("紧急遥测异常 1 条"))
        XCTAssertNil(try data.announcements(now:now,ledger:&ledger))
        let recovered = try packet(["telemetry":source([alarm("recovered",3,-1)])], previous:data)
        XCTAssertTrue(try XCTUnwrap(recovered.announcements(now:now,ledger:&ledger)).contains("已恢复"))
        XCTAssertEqual(recovered.total(.telemetry,now:now),0)
        XCTAssertThrowsError(try packet(["telemetry":source([alarm(),alarm("recovered")])]))
    }
    func testOneTaskMultiplePassesUnknownLinksAndRetryAttempts() throws {
        func task(_ id: String, _ links: [String]) -> Object {
            row(id,["passIDs":links,"stage":"质检","reason":"E-2","state":"active","firstAt":at(-300)])
        }
        func attempt(_ id: String, _ n: Int, _ state: String) -> Object {
            row(id,["passID":"P","batch":"B1","attempt":n,"status":state])
        }
        let data = try packet(["passes":source([pass("P"),pass("Q"),pass("A")]),
            "production":source([task("J1",["P","Q"]),task("J2",[]),task("J3",["X"])]),
            "uplinks":source([attempt("A1",1,"failed"),attempt("A2",2,"confirmed"),attempt("A3",3,"sent")])])
        XCTAssertEqual(data.production?.rows.count,3)
        XCTAssertEqual(data.unlinked(.production).count,2)
        XCTAssertEqual(data.total(.production,now:now),3)
        XCTAssertEqual(data.total(.uplinks,now:now),1)
        XCTAssertEqual(data.unconfirmedUplinkCount,1)
        XCTAssertEqual(data.uplinks?.rows.count,3)
        XCTAssertEqual(data.orderedPasses(channel:.production,pending:true).map(\.id),["P","Q"])
        XCTAssertEqual(data.orderedPasses(channel:.uplinks,pending:false).map(\.id),["P"])
        XCTAssertEqual(data.orderedPasses(channel:nil,pending:false).map(\.id),["P","Q","A"])
        var ledger = DutyMonitor.Ledger()
        let summary = try XCTUnwrap(data.announcements(now:now,ledger:&ledger))
        XCTAssertTrue(summary.contains("上注失败"))
        XCTAssertTrue(summary.contains("生产异常"))
    }
    func testOnlyExplicitReturnStatusMayCountAndLateReceiptClosesIt() throws {
        func receipt(_ id: String, _ status: String) -> Object {
            row(id,["passID":"P","status":status,"dueAt":at(-100)])
        }
        let data = try packet(["returns":source([receipt("A","overdue"),receipt("B","overduePartial"),receipt("C","partial")])])
        XCTAssertEqual(data.total(.returns,now:now),1)
        XCTAssertEqual(data.returns?.rows.first?.delay(asOf:now),100)
        XCTAssertNil(data.returns?.rows.last?.delay(asOf:now))
        func closed(_ id: String) -> Object {
            row(id,["passID":"P","status":"late","dueAt":at(-100),"completeAt":at(-10)],revision:2,change:-9)
        }
        let updated = try packet(["returns":source([closed("A"),closed("B"),receipt("C","partial")])],previous:data)
        XCTAssertEqual(updated.total(.returns,now:now),0)
        XCTAssertEqual(updated.returns?.rows.first?.delay(asOf:now),90)
        let unknown = try packet(["returns":source([receipt("X","unknown")])])
        XCTAssertNil(unknown.total(.returns,now:now))
        XCTAssertThrowsError(try packet(["returns":source([receipt("X","late")])]))
        XCTAssertThrowsError(try packet(["returns":source([receipt("X","complete")])]))
    }

    func testDashboardShowsFiveFrozenExamplesOnlyWhenDisconnected() throws {
        let idle = Feed.Dashboard(running: false, authorized: false, failed: false, received: false, packet: nil)
        XCTAssertTrue(idle.simulated)
        let sample = try XCTUnwrap(idle.packet)
        XCTAssertEqual(sample.channels, Feed.Channel.allCases)
        XCTAssertEqual(Feed.Channel.allCases.map { idle.total($0, now: .distantFuture) }, [2, 1, 1, 1, 2])
        XCTAssertEqual(sample.orderedPasses(channel: nil, pending: false).map(\.id), ["SIM-01", "SIM-02", "SIM-03"])
        XCTAssertEqual(sample.orderedPasses(channel: .production, pending: false).map(\.id), ["SIM-01", "SIM-02"])
        XCTAssertEqual(sample.channels.map(\.name), ["遥测异常", "生产异常", "上注异常", "回传异常", "设备异常"])
        XCTAssertTrue(sample.channels.filter { $0 != .devices }.allSatisfy { sample.unlinked($0).isEmpty })
        XCTAssertEqual(sample.unlinked(.devices).count, 1)
        XCTAssertEqual(sample.orderedPasses(channel: .devices, pending: true).map(\.id), ["SIM-01"])
        XCTAssertEqual(sample.unconfirmedUplinkCount, 1)
        XCTAssertTrue(sample.channels.allSatisfy { sample.rows($0).allSatisfy(\.valid) })
        var ledger = DutyMonitor.Ledger()
        XCTAssertNil(try sample.announcements(now: sample.generatedAt, ledger: &ledger))
        XCTAssertEqual(ledger, DutyMonitor.Ledger())
        XCTAssertThrowsError(try packet(["shiftID": sample.shiftID, "telemetry": source([])]))
        XCTAssertThrowsError(try packet(["version": sample.version, "returns": source([])]))
    }

    func testDashboardCannotMixExamplesWithLivePartialOrStaleResponses() throws {
        let data = try packet(["telemetry": source([alarm()]), "production": source([]),
                               "returns": source([], -121)])
        let board = Feed.Dashboard(running: true, authorized: true, failed: false, received: true, packet: data)
        XCTAssertFalse(board.simulated)
        XCTAssertEqual(board.packet, data)
        XCTAssertEqual(board.total(.telemetry, now: now), 1)
        XCTAssertNil(board.total(.uplinks, now: now))
        XCTAssertEqual(board.total(.production, now: now), 0)
        XCTAssertNil(board.total(.returns, now: now))
        XCTAssertNil(board.total(.telemetry, now: now.addingTimeInterval(121)))
        let failed = Feed.Dashboard(running: true, authorized: true, failed: true, received: true, packet: data)
        XCTAssertEqual(failed.packet, data)
        XCTAssertFalse(failed.simulated)
        XCTAssertTrue(failed.offline)
        XCTAssertTrue(Feed.Channel.allCases.allSatisfy { failed.total($0, now: now) == nil })
    }

    func testDashboardDoesNotExposePacketsDuringConnectionFailureOrAccountChanges() throws {
        let data = try packet(["telemetry": source([alarm()])])
        let connecting = Feed.Dashboard(running: true, authorized: true, failed: false, received: false, packet: nil)
        let v1 = Feed.Dashboard(running: true, authorized: true, failed: false, received: true, packet: nil)
        let revoked = Feed.Dashboard(running: true, authorized: false, failed: false, received: true, packet: data)
        let failed = Feed.Dashboard(running: false, authorized: false, failed: true, received: false, packet: data)
        let wrong = Feed.Dashboard(running: true, authorized: true, failed: false, received: true, packet: Feed.example)
        XCTAssertEqual(connecting, .connecting)
        XCTAssertEqual(v1, .eventsOnly)
        for board in [connecting, v1, revoked, failed, wrong] {
            XCTAssertFalse(board.simulated)
            XCTAssertNil(board.packet)
        }
        let stopped = Feed.Dashboard(running: false, authorized: false, failed: false, received: false, packet: data)
        XCTAssertEqual(stopped.packet, Feed.example)
        XCTAssertNotEqual(stopped.packet?.shiftID, data.shiftID)
    }

    private func equipment(_ id: String, deviceID: String = "unit-1", revision: Int = 1,
                           state: String = "active", level: String = "warning", passes: [String] = [],
                           changed: Double = -20) -> Object {
        row(id, ["deviceID": deviceID, "device": "RX-A", "station": "测试站", "code": "ERR-A",
                 "level": level, "state": state, "firstAt": at(-120), "passIDs": passes],
            revision: revision, change: changed)
    }

    func testDeviceOnlyAndLegacySnapshotsStaySeparateWhenVisibilityChanges() throws {
        let legacy: Object = ["telemetry": source([]), "production": source([]),
                              "uplinks": source([]), "returns": source([])]
        let four = try packet(legacy)
        XCTAssertEqual(four.channels, [.telemetry, .production, .uplinks, .returns])
        XCTAssertNil(four.devices)
        XCTAssertNil(four.total(.devices, now: now))
        let only = try packet(["devices": source([equipment("e1")])], previous: four)
        XCTAssertEqual(only.channels, [.devices])
        XCTAssertEqual(only.total(.devices, now: now), 1)
        XCTAssertNil(only.total(.telemetry, now: now))
        XCTAssertTrue(only.orderedPasses(channel: .devices, pending: false).isEmpty)
        XCTAssertEqual(only.unlinked(.devices).map { $0.id }, ["e1"])
        let removed = try packet(legacy, previous: only)
        let board = Feed.Dashboard(running: true, authorized: true, failed: false, received: true, packet: removed)
        XCTAssertNil(board.total(.devices, now: now))
        XCTAssertTrue(removed.rows(.devices).isEmpty)
        let empty = try packet(["devices": source([])])
        XCTAssertEqual(empty.total(.devices, now: now), 0)
        XCTAssertNil(empty.total(.devices, now: now.addingTimeInterval(121)))
        XCTAssertNil(try packet(["devices": source([], complete: false)]).total(.devices, now: now))
    }

    func testDeviceTotalsCountEquipmentOnceAndKeepEveryAlarmAndIndependentRow() throws {
        let linked = equipment("e1", passes: ["P", "Q"])
        let critical = equipment("e2", level: "critical", passes: ["P"])
        let independent = equipment("e3", deviceID: "unit-2")
        let done = equipment("e4", deviceID: "unit-3", state: "recovered", passes: ["Z"])
        let data = try packet(["passes": source([pass("Q"), pass("P")]),
                               "devices": source([linked, critical, independent, linked, done])])
        XCTAssertEqual(data.rows(.devices).count, 4)
        XCTAssertEqual(data.total(.devices, now: now), 2)
        XCTAssertEqual(data.orderedPasses(channel: .devices, pending: true).map(\.id), ["P", "Q"])
        XCTAssertEqual(data.unlinked(.devices).map { $0.id }, ["e3", "e4"])
        var ledger = DutyMonitor.Ledger()
        let spoken = try XCTUnwrap(data.announcements(now: now, ledger: &ledger))
        XCTAssertTrue(spoken.contains("紧急设备异常 1 台，设备异常 1 台"))
        for privateText in ["unit-1", "RX-A", "测试站", "ERR-A", "e2"] { XCTAssertFalse(spoken.contains(privateText)) }
        XCTAssertNil(try data.announcements(now: now, ledger: &ledger))
        let recovered = equipment("e1", revision: 2, state: "recovered", passes: ["P","Q"], changed: -10)
        let revised = try packet(["devices": source([recovered, critical, independent, done])], previous: data)
        XCTAssertEqual(revised.total(.devices, now: now), 2)
        XCTAssertEqual(revised.orderedPasses(channel: .devices, pending: true).count, 0)
        let clear = equipment("e2", revision: 2, state: "recovered", level: "critical", passes: ["P"], changed: -5)
        let latest = try packet(["devices": source([recovered, critical, clear, independent, done])], previous: revised)
        XCTAssertEqual(latest.total(.devices, now: now), 1)
    }

    func testDeviceDowngradeConflictSilenceAndReassignmentAreNotResolutions() throws {
        let event = equipment("e", revision: 2)
        let data = try packet(["devices": source([event])])
        for rows in [[], [equipment("e")]] {
            let incomplete = try packet(["devices": source(rows)], previous: data)
            XCTAssertNil(incomplete.total(.devices, now: now))
            XCTAssertEqual(incomplete.devices?.rows.first?.revision, 2)
            XCTAssertEqual(incomplete.devices?.rows.first?.state, .active)
        }
        let replacement = equipment("e", deviceID: "other", revision: 3, state: "recovered")
        XCTAssertThrowsError(try packet(["devices": source([replacement])], previous: data))
        XCTAssertThrowsError(try packet(["devices": source([replacement, event])]))
        XCTAssertThrowsError(try packet(["devices": source([event, equipment("e", revision: 2, state: "recovered")])]))
        XCTAssertThrowsError(try packet(["devices": source([equipment("e", revision: 3, changed: -25)])], previous: data))
        let stale = try packet(["devices": source([event], -1)], previous: data)
        var ledger = DutyMonitor.Ledger()
        XCTAssertNil(stale.total(.devices, now: now))
        XCTAssertNil(try stale.announcements(now: now, ledger: &ledger))
    }

    func testStrictDeviceFieldsAndMissingLinkListRejected() throws {
        let base = equipment("e")
        for field in ["deviceID", "device", "station", "code", "state", "level", "firstAt", "passIDs"] {
            var missing = base
            missing.removeValue(forKey: field)
            XCTAssertThrowsError(try packet(["devices": source([missing])]), field)
        }
        let malformed: [Object] = [
            ["deviceID": "-x"], ["deviceID": String(repeating: "u", count: 49)],
            ["device": "    "], ["station": "http://test.example"], ["code": "a\u{202e}"],
            ["firstAt": at(-5)], ["state": "idle"], ["level": "unknown"], ["notes": "secret"],
            ["passIDs": ["A", "A"]], ["passIDs": [""]], ["passIDs": ["not a token"]],
            ["passIDs": (0..<129).map { "P-\($0)" }]
        ]
        for invalid in malformed {
            XCTAssertThrowsError(try packet(["devices": source([base.merging(invalid) { _, new in new }])]))
        }
        let boundary = equipment("ok", deviceID: String(repeating: "A", count: 48),
                                 passes: (0..<128).map { "P-\($0)" })
        XCTAssertEqual(try packet(["devices": source([boundary])]).total(.devices, now: now), 1)
    }

    func testSentAndUnknownArePendingReviewButNotFailures() throws {
        func attempt(_ id: String, _ n: Int, _ state: String) -> Object {
            row(id, ["passID": "P", "batch": "A", "attempt": n, "status": state])
        }
        let rows = [attempt("u1", 1, "sent"), attempt("u2", 2, "unknown"), attempt("u3", 3, "pending"),
                    attempt("u4", 4, "running"), attempt("u5", 5, "confirmed"), attempt("u6", 6, "notRequired")]
        let data = try packet(["passes": source([pass("P")]), "uplinks": source(rows + [rows[0]])])
        XCTAssertEqual(data.total(.uplinks, now: now), 0)
        XCTAssertEqual(data.unconfirmedUplinkCount, 2)
        XCTAssertEqual(data.orderedPasses(channel: .uplinks, pending: true).map(\.id), ["P"])
        var ledger = DutyMonitor.Ledger()
        XCTAssertNil(try data.announcements(now: now, ledger: &ledger))
        let failed = attempt("u7", 7, "failed")
        let bad = try packet(["uplinks": source(rows + [failed, failed])], previous: data)
        XCTAssertEqual(bad.total(.uplinks, now: now), 1)
        XCTAssertEqual(bad.unconfirmedUplinkCount, 2)
        XCTAssertTrue(try XCTUnwrap(bad.announcements(now: now, ledger: &ledger)).contains("上注失败 1 条"))
    }
}
