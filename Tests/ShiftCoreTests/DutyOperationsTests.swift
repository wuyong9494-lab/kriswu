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
        XCTAssertEqual(data.total(.uplinks,now:now),2)
        XCTAssertEqual(data.uplinks?.rows.count,3)
        XCTAssertEqual(data.orderedPasses(channel:.production,pending:true).map(\.id),["P","Q"])
        XCTAssertEqual(data.orderedPasses(channel:.uplinks,pending:false).map(\.id),["P"])
        XCTAssertEqual(data.orderedPasses(channel:nil,pending:false).map(\.id),["P","Q","A"])
        var ledger = DutyMonitor.Ledger()
        let summary = try XCTUnwrap(data.announcements(now:now,ledger:&ledger))
        XCTAssertTrue(summary.contains("上注失败"))
        XCTAssertTrue(summary.contains("异常生产任务"))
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

    func testDashboardShowsFourFrozenExamplesOnlyWhenDisconnected() throws {
        let idle = Feed.Dashboard(running: false, authorized: false, failed: false, received: false, packet: nil)
        XCTAssertTrue(idle.simulated)
        let sample = try XCTUnwrap(idle.packet)
        XCTAssertEqual(sample.channels, Feed.Channel.allCases)
        XCTAssertEqual(Feed.Channel.allCases.map { idle.total($0, now: .distantFuture) }, [2, 1, 1, 1])
        XCTAssertEqual(sample.orderedPasses(channel: nil, pending: false).map(\.id), ["SIM-01", "SIM-02", "SIM-03"])
        XCTAssertEqual(sample.orderedPasses(channel: .production, pending: false).map(\.id), ["SIM-01", "SIM-02"])
        XCTAssertTrue(sample.channels.allSatisfy { sample.unlinked($0).isEmpty })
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
}
