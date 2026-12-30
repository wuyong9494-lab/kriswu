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

    func testDeliverySurvivesRestartAndTracksSubmissionsAndReviewSeparately() throws {
        var item = fixture()
        let old = try JSONEncoder().encode(item)
        XCTAssertNil(try JSONDecoder().decode(TaskFile.self, from: old).lastDelivery)
        try item.receive(snapshot(received()))
        item.rememberDelivery()
        let saved = try JSONEncoder().encode(item)
        item = try JSONDecoder().decode(TaskFile.self, from: saved).restored()
        XCTAssertTrue(item.updatedAfterDelivery.isEmpty)
        try item.receive(snapshot(received(2)))
        XCTAssertEqual(item.updatedAfterDelivery.map(\.employeeID), ["0011"])
        try item.setReviewed(true, for: item.participants[1], version: 1)
        XCTAssertEqual(item.updatedAfterDelivery.map(\.employeeID), ["0011", "0022"])
        item.rememberDelivery()
        XCTAssertTrue(item.updatedAfterDelivery.isEmpty)
        try item.receive(snapshot(received(3, returned: true)))
        XCTAssertEqual(item.updatedAfterDelivery.map(\.employeeID), ["0011"])
    }

    func testArchivalCopyOmitsAccessMaterialAndRejectsInProgressTask() throws {
        let seed = fixture()
        let deadline = Int(Date().timeIntervalSince1970) + 1000
        let entries = seed.participants.map {
            TaskFile.Invitation.Entry(ref: $0.id, proof: "must-not-travel", box: "hidden-payload", count: $0.rows.count)
        }
        var item = TaskFile(invitation: .init(id: seed.id, months: seed.months, deadline: deadline, members: entries),
                            participants: seed.participants, created: seed.created, digest: seed.digest, originalName: seed.originalName)
        var entry = received()
        entry.addedCount = 0
        entry.extrasBox = "private-extras"
        entry.changes = .init(departure: "", additions: [])
        try item.receive(snapshot(entry, deadline: deadline))
        XCTAssertThrowsError(try item.archivalCopy())
        try item.receive(snapshot(entry, deadline: deadline, closed: true))
        let archive = try item.archivalCopy()
        XCTAssertEqual(archive.count, item.count)
        XCTAssertEqual(archive.lastSync, item.lastSync)
        XCTAssertEqual(try archive.mappedValues(), try item.mappedValues())
        let json = String(decoding: try JSONEncoder().encode(archive), as: UTF8.self)
        for marker in ["must-not-travel", "hidden-payload", "private-extras"] { XCTAssertFalse(json.contains(marker)) }
        XCTAssertEqual(item.invitation.members.first?.proof, "must-not-travel")
    }

    func testHistoricalOverageCanBeCorrectedButNotClearedByApproval() throws {
        var file = fixture()
        let person = file.participants[0]
        let deadline = Int(Date().timeIntervalSince1970) + 3600
        try file.receive(snapshot(received(1, [[21,23],[0,1]]), deadline: deadline))
        XCTAssertTrue(file.needsReview(person))
        XCTAssertTrue(file.reviewReasons(person).contains { $0.contains("退回") })
        XCTAssertThrowsError(try file.setReviewed(true, for: person, version: 1))
        XCTAssertEqual(file.exportKind, .progress)
        try file.receive(snapshot(received(2, [[21,23],[0,0]]), deadline: deadline))
        XCTAssertFalse(file.needsReview(person))
        XCTAssertEqual(file.exportKind, .full)
    }

    func testHistorySelectsActualPeriodsAndKeepsOverlappingWorkbooksSeparate() throws {
        let baseline = fixture()
        func make(_ id: String, _ months: [String], created: TimeInterval, days: [Double]) throws -> TaskFile {
            let columns = months.map { DutyHoursWorkbook.Month(key: $0, days: 23) }
            var file = TaskFile(invitation: .init(id: id, months: columns, deadline: 500, members: []),
                                participants: [.init(id: "a", name: "甲", employeeID: "0011", rows: [4])],
                                created: Date(timeIntervalSince1970: created), digest: id, originalName: baseline.originalName)
            try file.receive(.init(id: id, deadline: 500, closed: id == "older", members: [received(1, [days])]))
            return try JSONDecoder().decode(TaskFile.self, from: JSONEncoder().encode(file)).restored()
        }
        let older = try make("older", ["2027-01", "2026-11"], created: 10, days: [7, 15])
        let newer = try make("newer", ["2026-11", "2027-02"], created: 20, days: [18, 2])
        let history = DutyHoursHistory([older, newer])
        XCTAssertEqual(history.years, ["2027", "2026"])
        XCTAssertEqual(history.months(in: "2027"), ["2027-02", "2027-01"])
        XCTAssertEqual(history.months(in: "2026"), ["2026-11"])
        XCTAssertTrue(history.tasks(in: "2026-12").isEmpty)
        let tasks = history.tasks(in: "2026-11")
        XCTAssertEqual(tasks.map(\.id), ["newer", "older"])
        XCTAssertEqual(try tasks.map { try $0.total(XCTUnwrap($0.monthIndex("2026-11"))) }, [18, 15])
        XCTAssertEqual(tasks.map(\.exportKind), [.cached, .full])
        XCTAssertEqual(older.displayedColumns(for: "2026-11"), [1])
        XCTAssertEqual(older.displayedColumns(for: nil), [0, 1])
        XCTAssertEqual(older.displayedColumns(for: "2027-02"), [])
        XCTAssertEqual(try older.mappedValues(), [4: [7, 15]])
        XCTAssertTrue(DutyHoursHistory([]).years.isEmpty)
    }

    func testTwelveMonthHistoryDoesNotMutateTheTypedWorkbookOrderOrSubmission() throws {
        let keys = (1...12).map { String(format: "2026-%02d", $0) }
        let columns = keys.map { DutyHoursWorkbook.Month(key: $0, days: 23) }
        let invitation = TaskFile.Invitation(id: "demo", months: columns, deadline: 500, members: [])
        let person = TaskFile.Participant(id: "a", name: "测试", employeeID: "0001", rows: [8])
        var yearly = TaskFile(invitation: invitation, participants: [person], created: Date(),
                              digest: "sample", originalName: "sample.xlsx")
        let values = (1...12).map { Double($0) + 0.25 }
        try yearly.receive(.init(id: yearly.id, deadline: 500, closed: true,
                                 members: [received(1, [values])]))
        let history = DutyHoursHistory([try yearly.restored()])
        XCTAssertEqual(history.months(in: "2026"), Array(keys.reversed()))
        for (index, key) in keys.enumerated() {
            let task = try XCTUnwrap(history.tasks(in: key).first)
            XCTAssertEqual(task.displayedColumns(for: key), [index])
            XCTAssertEqual(task.reportedDays(for: person, in: key), values[index])
            XCTAssertEqual(task.count, 1)
            XCTAssertEqual(try task.mappedValues(), [8: values])
            XCTAssertEqual(task.lastSync, yearly.lastSync)
        }
        XCTAssertTrue(DutyHoursHistory([]).tasks(in: keys[0]).isEmpty)
    }

    func testMonthlyRosterPreservesZeroAndExcludesUnsubmittedOrReturnedRows() throws {
        var file = fixture()
        let a = file.participants[0], b = file.participants[1]
        XCTAssertNil(file.reportedDays(for: a, in: "2026-12"))
        try file.receive(snapshot(received(1, [[0, 1.25], [0, 2.10]])))
        XCTAssertEqual(file.reportedDays(for: a, in: "2026-11"), 0)
        XCTAssertEqual(file.reportedDays(for: a, in: "2026-12"), 3.35)
        XCTAssertEqual(file.reportedDays(for: b, in: "2026-12"), 22)
        XCTAssertNil(file.reportedDays(for: a, in: "2026-10"))
        try file.receive(snapshot(received(2, returned: true)))
        XCTAssertNil(file.reportedDays(for: a, in: "2026-11"))
        var unreadable = received(3)
        unreadable.unreadable = true
        try file.receive(snapshot(unreadable))
        XCTAssertNil(file.reportedDays(for: a, in: "2026-12"))
        XCTAssertEqual(file.total(1), 22)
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

    func testReviewPreservesValuesAndSurvivesReorderUntilWithdrawn() throws {
        var file = fixture()
        let person = file.participants[1]
        var report = snapshot(received(), deadline: Int(Date().timeIntervalSince1970) + 3_600)
        try file.receive(report)
        XCTAssertEqual(file.checked.map(\.id), ["a"])
        XCTAssertEqual(file.reviewReasons(person), ["2026-12 实填 22 天，原表 23 天"])
        XCTAssertFalse(file.readyForDelivery)
        let before = file
        try file.setReviewed(true, for: person, version: 1)
        XCTAssertEqual(try file.mappedValues(), try before.mappedValues())
        XCTAssertEqual(file.reviewReasons(person), before.reviewReasons(person))
        XCTAssertTrue(file.readyForDelivery)
        XCTAssertEqual(file.checked.count, 2)
        XCTAssertTrue(file.exceptions.isEmpty)
        XCTAssertFalse(file.matchesForExport(before))
        XCTAssertTrue(file.changedParticipants(since: before).isEmpty)
        let time = try XCTUnwrap(file.reviewedAt(person))
        let saved = try JSONDecoder().decode(TaskFile.self, from: JSONEncoder().encode(file))
        report.members.reverse()
        try file.receive(report)
        XCTAssertTrue(file.matchesForExport(saved))
        XCTAssertEqual(file.reviewedAt(person), time)
        try file.setReviewed(false, for: person, version: 1)
        XCTAssertTrue(file.needsReview(person))
        XCTAssertTrue(file.matchesForExport(before))
        XCTAssertFalse(file.matchesForExport(saved))
    }

    func testStaleUnsubmittedReturnedAndUnreadableRowsCannotBeApproved() throws {
        var file = fixture()
        let person = file.participants[0]
        try file.receive(snapshot(received(0, nil)))
        XCTAssertThrowsError(try file.setReviewed(true, for: person, version: 0))
        try file.receive(snapshot(received(1, [[19.75, 23], [0, 0]])))
        XCTAssertEqual(file.reviewReasons(person), ["2026-11 实填 19.75 天，原表 21 天"])
        try file.setReviewed(true, for: person, version: 1)
        XCTAssertThrowsError(try file.setReviewed(false, for: person, version: 0))
        XCTAssertTrue(file.isReviewed(person))
        let verified = file
        try file.receive(snapshot(received(2, returned: true)))
        XCTAssertFalse(file.isReviewed(person))
        XCTAssertEqual(file.changedParticipants(since: verified).map(\.id), ["a"])
        XCTAssertThrowsError(try file.setReviewed(true, for: person, version: 2))
        var bad = received(3)
        bad.unreadable = true
        try file.receive(snapshot(bad))
        XCTAssertTrue(file.needsReview(person))
        XCTAssertThrowsError(try file.setReviewed(true, for: person, version: 3))
        XCTAssertFalse(file.readyForDelivery)
        try file.receive(snapshot(received(4, [[19.75, 23], [0, 0]])))
        XCTAssertThrowsError(try file.setReviewed(true, for: person, version: 1))
        XCTAssertTrue(file.needsReview(person))
    }

    func testRefreshInvalidatesChangedVersionAndChangedContentEvenWithSameTotal() throws {
        var file = fixture()
        let person = file.participants[0], other = file.participants[1]
        try file.receive(snapshot(received(1, [[20, 5], [0, 18]])))
        try file.setReviewed(true, for: other, version: 1)
        try file.setReviewed(true, for: person, version: 1)
        let approved = file
        XCTAssertFalse(file.readyForDelivery, "An unsealed expired snapshot is still a cached export.")
        try file.receive(snapshot(received(1, [[20, 4], [0, 19]])))
        XCTAssertFalse(file.isReviewed(person))
        XCTAssertTrue(file.isReviewed(other))
        XCTAssertFalse(file.matchesForExport(approved))
        try file.setReviewed(true, for: person, version: 1)
        let updated = file
        try file.receive(snapshot(received(2, [[20, 4], [0, 19]])))
        XCTAssertFalse(file.isReviewed(person))
        XCTAssertTrue(file.isReviewed(other))
        XCTAssertEqual(file.changedParticipants(since: updated).map(\.id), ["a"])
        var enhanced = try XCTUnwrap(file.status)
        enhanced.enhanced = true
        try file.receive(enhanced)
        XCTAssertFalse(file.isReviewed(other))
        let original = file
        try file.receive(.init(id: file.id, deadline: 900, closed: false, members: enhanced.members, enhanced: true))
        XCTAssertFalse(file.matchesForExport(original))
        XCTAssertTrue(file.changedParticipants(since: original).isEmpty)
    }

    func testNewProjectsAndDateAreGroupedByPersonAndConflictsReopenReview() throws {
        var file = fixture()
        let person = file.participants[0]
        var a = received(1, [[10, 10], [3, 8], [8, 5]])
        let project = TaskFile.Project(code: "P01", title: "联调", start: "", end: "")
        a.addedCount = 1
        a.changes = .init(departure: "2026-12-20", additions: [project])
        a.reviewNotes = ["新增离职日期", "手填项目 P01"]
        try file.receive(snapshot(a))
        XCTAssertEqual(file.reviewReasons(person), ["新增离职日期 2026-12-20", "手填项目 P01 · 联调"])
        try file.setReviewed(true, for: person, version: 1)
        var b = TaskFile.Submission(ref: "b", version: 2, submittedAt: 3, returned: false,
                                    values: [[15, 21], [5, 2], [1, 0]], addedCount: 2)
        b.changes = .init(departure: "", additions: [
            .init(code: "ｐ０１", title: "测试", start: "", end: ""),
            .init(code: "P02", title: "联调", start: "", end: "")
        ])
        try file.receive(.init(id: file.id, deadline: 500, closed: false, members: [a, b]))
        XCTAssertEqual(file.exceptions.map(\.id), ["a", "b"])
        XCTAssertFalse(file.isReviewed(person))
        let reasons = file.reviewReasons(person)
        XCTAssertTrue(reasons.contains { $0.contains("同名异号") })
        XCTAssertTrue(reasons.contains { $0.contains("同号异名") })
        XCTAssertTrue(file.reviewReasons(file.participants[1]).contains("新增项目 P02 · 联调"))
        XCTAssertEqual(file.additionCount, 3)
        let groups = file.additionGroups
        XCTAssertEqual(groups.map(\.id), ["P01", "P02"])
        XCTAssertEqual(groups.first?.code, "P01")
        XCTAssertEqual(groups.first?.participants.map(\.id), ["a", "b"])
        XCTAssertEqual(groups.first?.titles, ["联调", "测试"].sorted())
        XCTAssertTrue(groups.allSatisfy(\.hasConflict))
        XCTAssertEqual(file.total(0), 42)
        try file.setReviewed(true, for: person, version: 1)
        let returned = TaskFile.Submission(ref: "b", version: 3, submittedAt: 0, returned: true,
                                           values: b.values, addedCount: 2)
        try file.receive(.init(id: file.id, deadline: 500, closed: false, members: [a, returned]))
        XCTAssertEqual(file.exceptions.map(\.id), ["a"])
        XCTAssertFalse(file.reviewReasons(person).contains { $0.contains("同号异名") })
        XCTAssertEqual(file.additionGroups.map(\.hasConflict), [false])
        XCTAssertEqual(file.additionGroups.first?.participants.map(\.id), ["a"])
    }

    func testOlderSavedTaskDefaultsToNoManualReview() throws {
        var file = fixture()
        try file.receive(snapshot(received()))
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(file)) as? [String: Any])
        document.removeValue(forKey: "reviewMarks")
        document.removeValue(forKey: "projectWarnings")
        let restored = try JSONDecoder().decode(TaskFile.self, from: JSONSerialization.data(withJSONObject: document)).restored()
        XCTAssertEqual(restored.checked.map(\.id), ["a"])
        XCTAssertEqual(restored.exceptions.map(\.id), ["b"])
        XCTAssertNil(restored.reviewedAt(restored.participants[1]))
        XCTAssertEqual(try restored.mappedValues(), try file.mappedValues())
        XCTAssertEqual(restored.lastSync, file.lastSync)
    }

    func testRestoreRejectsCorruptedRowsBeforeAnyUIReadsThem() throws {
        var file = fixture()
        XCTAssertNil(try file.restored().lastSync)
        try file.receive(snapshot(received()))
        try file.setReviewed(true, for: file.participants[1], version: 1)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(file)) as? [String: Any])
        var status = try XCTUnwrap(document["status"] as? [String: Any])
        var rows = try XCTUnwrap(status["members"] as? [[String: Any]])
        for bad in [[[21.0]], [[1.0e20, 23.0]], [[0.1, 16], [0, 7]]] {
            rows[0]["values"] = bad
            status["members"] = rows
            document["status"] = status
            let data = try JSONSerialization.data(withJSONObject: document)
            let decoded = try JSONDecoder().decode(TaskFile.self, from: data)
            XCTAssertThrowsError(try decoded.restored())
        }
        let validData = try JSONEncoder().encode(file)
        let valid = try JSONDecoder().decode(TaskFile.self, from: validData).restored()
        XCTAssertEqual(valid.lastSync, file.lastSync)
        XCTAssertTrue(valid.matchesForExport(file))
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
