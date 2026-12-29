import XCTest
@testable import ShiftCore

final class DutyHoursCollectionTests: XCTestCase {
    typealias TaskFile = DutyHoursCollection
    private func fixture() -> TaskFile {
        let months = [DutyHoursWorkbook.Month(key: "2026-11", days: 21), .init(key: "2026-12", days: 23)]
        return TaskFile(invitation: .init(id: "demo", months: months, deadline: 500, members: []),
                        participants: [.init(id: "a", name: "同名", employeeID: "0011", rows: [4, 31]),
                                       .init(id: "b", name: "同名", employeeID: "0022", rows: [7])],
                        created: Date(), digest: "sample", originalName: "sample.xlsx")
    }
    private func received(_ version: Int = 1, _ values: [[Double]]? = [[0.1, 0], [20.9, 23]],
                          returned: Bool = false) -> TaskFile.Submission {
        .init(ref: "a", version: version, submittedAt: values == nil ? 0 : 1,
              returned: returned, values: values)
    }
    private func snapshot(_ a: TaskFile.Submission, deadline: Int = 500, closed: Bool = false) -> TaskFile.Status {
        .init(id: "demo", deadline: deadline, closed: closed, members: [
            .init(ref: "b", version: 1, submittedAt: 1, returned: false, values: [[21, 22]]), a])
    }

    func testGroupInvitationHasOnlyPeriodBeijingDeadlineAndOriginalLink() throws {
        var file = fixture()
        try file.receive(snapshot(received(), deadline: 1_799_110_860))
        let address = "https://hours.example.invalid/hours/test#synthetic"
        let message = file.invitationMessage(address: address, reminder: false)
        XCTAssertEqual(message.components(separatedBy: "\n"),
                       ["2026年11–12月工时填报", "1月5日 09:01 截止", address])
        let reminder = file.invitationMessage(address: address, reminder: true)
        XCTAssertTrue(reminder.hasSuffix("\n" + address))
        XCTAssertTrue(reminder.contains("未交或已退回"))
        for content in [message, reminder] {
            XCTAssertFalse(content.contains("同名"))
            XCTAssertFalse(content.contains(file.originalName))
            XCTAssertFalse(content.contains("0011"))
        }
    }

    func testSharePeriodsDoNotImplyUnrequestedMonths() {
        func period(_ keys: [String]) -> String {
            let months = keys.map { DutyHoursWorkbook.Month(key: $0, days: 21) }
            return TaskFile(invitation: .init(id: "test", months: months, deadline: 500, members: []),
                            participants: [], created: Date(), digest: "", originalName: "").invitationPeriod
        }
        XCTAssertEqual(period(["2026-02"]), "2026年2月")
        XCTAssertEqual(period(["2026-03", "2026-01"]), "2026年1、3月")
        XCTAssertEqual(period(["2026-12", "2027-01"]), "2026.12、2027.01")
        XCTAssertEqual(period((1...12).map { String(format: "2026-%02d", $0) }), "2026年1–12月")
    }

    func testRoundTripKeepsOriginalRowOrderAndReviewFlags() throws {
        var file = fixture()
        try file.receive(snapshot(received()))
        let recovered = try JSONDecoder().decode(TaskFile.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(recovered.exceptions.map(\.id), ["b"])
        XCTAssertEqual(recovered.total(0), 42)
        XCTAssertEqual(recovered.total(1), 45)
        XCTAssertEqual(try recovered.mappedValues(), [4: [0.1, 0], 7: [21, 22], 31: [20.9, 23]])
    }

    func testReturnAndResubmitReplaceInsteadOfAccumulating() throws {
        var file = fixture()
        try file.receive(snapshot(received(0, nil)))
        XCTAssertThrowsError(try file.mappedValues())
        try file.receive(snapshot(received()))
        try file.receive(snapshot(received(2, returned: true)))
        XCTAssertEqual(file.pending.map(\.id), ["a"])
        XCTAssertEqual(file.total(0), 21)
        XCTAssertThrowsError(try file.mappedValues())
        try file.receive(snapshot(received(3, [[3, 4], [18, 19]])))
        XCTAssertEqual(try file.mappedValues()[4], [3, 4])
        XCTAssertThrowsError(try file.receive(snapshot(received())))
        XCTAssertEqual(file.total(0), 42)
    }

    func testExpiredUnsealedExportNeverHasFinalFilename() throws {
        var file = fixture()
        try file.receive(snapshot(received(0, nil)))
        XCTAssertEqual(file.exportKind, .cached)
        XCTAssertEqual(file.exportName, "sample_本机记录_1人共2人.xlsx")
        try file.receive(snapshot(received()))
        XCTAssertEqual(file.exportName, "sample_本机记录_2人共2人.xlsx")
        try file.receive(snapshot(received(), closed: true))
        XCTAssertEqual(file.exportKind, .full)
        XCTAssertEqual(file.exportName, file.originalName)
    }

    func testInvalidSnapshotsNeverReplaceVerifiedResults() throws {
        var file = fixture()
        try file.receive(snapshot(received()))
        for values in [[[1,2]], [[1],[2]], [[0.001,0],[0,0]], [[21,23],[11,0]],
                       [[Double.infinity,0],[0,0]], [[0,1],[0,-1]]] {
            XCTAssertThrowsError(try file.receive(snapshot(received(2, values))))
        }
        XCTAssertThrowsError(try file.receive(.init(id: "other", deadline: 500, closed: false,
                                                     members: snapshot(received()).members)))
        XCTAssertThrowsError(try file.receive(.init(id: "demo", deadline: 500, closed: false,
                                                     members: [received(), received()])))
        XCTAssertEqual(file.count, 2)
        XCTAssertEqual(file.total(0), 42)
    }

    func testExtensionAndSealCannotRevertOnDelayedResponses() throws {
        var file = fixture()
        try file.receive(snapshot(received(), deadline: 800))
        XCTAssertEqual(file.deadline.timeIntervalSince1970, 800)
        XCTAssertThrowsError(try file.receive(snapshot(received())))
        try file.receive(snapshot(received(), deadline: 800, closed: true))
        XCTAssertThrowsError(try file.receive(snapshot(received(), deadline: 800)))
        XCTAssertEqual(file.status?.closed, true)
    }
}
