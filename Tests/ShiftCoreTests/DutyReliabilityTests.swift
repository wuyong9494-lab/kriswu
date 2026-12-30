import XCTest
@testable import ShiftCore

final class DutyReliabilityTests: XCTestCase {
    private let ref = DayKey(year: 2026, month: 12, day: 31)
    private let matcher = ShiftMatcher(types: ShiftType.defaults)

    private func entries(_ body: String) -> [DayKey: String] {
        let request = CapturedRequest(url: "https://example.invalid/my?from=2026-12-28&end=2027-01-03", method: "GET")
        return ScheduleReplyPolicy.entries(body, request: request, aliases: ["示例甲"], matcher: matcher, reference: ref)
    }

    func testRejectsInvalidWeeksEvenWhenResponseContainsOldScheduleRows() {
        for body in ["{}", "[]", #"{"message":"未登录"}"#, #"{"code":"AUTH_EXPIRED"}"#,
                     #"{"status":"401"}"#, #"{"data":null}"#, #"{"code":200,"data":[]}"#,
                     #"{"code":"AUTH_EXPIRED","data":[{"date":"2026-12-31","shiftName":"组A"}]}"#,
                     #"{"status":"401","list":[{"date":"2026-12-31","shiftName":"组A"}]}"#,
                     #"{"success":false,"days":[{"date":"2026-12-31","shiftName":"组A"}]}"#,
                     #"{"data":{"ok":false,"rows":[{"date":"2026-12-31","shiftName":"组A"}]}}"#,
                     #"[{"date":"2027-01-04","shiftName":"组B"}]"#,
                     #"[{"date":"2026-12-31","userName":"示例乙","shiftName":"组B"}]"#] {
            XCTAssertTrue(entries(body).isEmpty, body)
        }
    }

    func testPartialResponsePreservesMissingAndNullRowsButAllowsExplicitUnassigned() {
        let body = #"{"code":"200","data":[{"date":"2026-12-31","shiftName":"组A"},{"date":"2027-01-01"},{"date":"2027-01-02","shiftName":null},{"date":"2027-01-03","shiftName":""}]}"#
        XCTAssertEqual(entries(body), [ref: "组A", ref.adding(days: 3, calendar: Calendar(identifier: .gregorian)): "无分工"])
        XCTAssertEqual(entries(#"[{"date":"2026-12-31","shiftName":""}]"#), [ref: "无分工"])
    }

    func testReviewBindsInputChangeAndExpiry() {
        let input = SyncInputIdentity(aliases: [], sourceURL: "site", sourceUsername: "one", syncViaWeb: true)
        let other = SyncInputIdentity(aliases: [], sourceURL: "site", sourceUsername: "two", syncViaWeb: true)
        let change = ScheduleChange(day: ref, old: "组B", new: "组A")
        let now = Date()
        let review = PendingScheduleReview(input: input, changes: [change], now: now)
        XCTAssertTrue(review.approves([change], input: input, now: now))
        XCTAssertFalse(review.approves([change], input: other, now: now))
        XCTAssertFalse(review.approves([change], input: input, now: now.addingTimeInterval(901)))
        XCTAssertFalse(review.approves([.init(day: ref, old: "组B", new: "夜班")], input: input))
    }

    func testChangeRepaymentAcrossYearIsAtomicAndRepeatable() throws {
        var records: [SwapRecord] = []
        let second = ref.adding(days: 1, calendar: Calendar(identifier: .gregorian))
        let third = ref.adding(days: 2, calendar: Calendar(identifier: .gregorian))
        func save(_ date: DayKey?, _ expected: SwapLedger.Registration) -> Bool {
            SwapLedger.register(day: ref, person: "示例甲", post: "白班", returning: date,
                                returnPost: "组C", expected: expected, into: &records)
        }
        XCTAssertTrue(save(nil, .insert))
        XCTAssertEqual(SwapLedger.balances(records)["示例甲"], -1)
        XCTAssertTrue(save(second, .reschedule(previous: nil)))
        let ids = Set(records.map(\.id))
        XCTAssertFalse(save(third, .reschedule(previous: nil)))
        XCTAssertTrue(save(third, .reschedule(previous: second)))
        XCTAssertTrue(save(third, .unchanged))
        XCTAssertEqual(records.map(\.day), [third, ref])
        XCTAssertEqual(Set(records.map(\.id)), ids)
        XCTAssertEqual(SwapLedger.balances(records)["示例甲"], 0)
        records = try JSONDecoder().decode([SwapRecord].self, from: JSONEncoder().encode(records))
        let id = try XCTUnwrap(records.first?.id)
        SwapLedger.toggleSettled(id, in: &records)
        XCTAssertTrue(records.allSatisfy(\.settled))
        XCTAssertFalse(save(second, .reschedule(previous: third)))
        SwapLedger.toggleSettled(id, in: &records)
        SwapLedger.cancel(id, in: &records)
        XCTAssertTrue(records.isEmpty)
    }

    func testOldLedgerIsPreservedAndCannotBeSilentlyRepaired() throws {
        let old = SwapRecord(day: ref, person: "示例乙", myOld: "班", myNew: "休息", effect: -1, manual: true)
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("transactionID"))
        var records = [try JSONDecoder().decode(SwapRecord.self, from: data)]
        XCTAssertFalse(SwapLedger.register(day: ref, person: old.person, post: "班", returning: ref.adding(days: 1, calendar: Calendar(identifier: .gregorian)),
                                           returnPost: "组A", expected: .insert, into: &records))
        XCTAssertEqual(records, [old])
    }

    func testReminderReceiptChecksFollowUpAndTriggerEvenWhenCountsAreEqual() {
        let now = Date()
        let fire = now.addingTimeInterval(60)
        let expected = ["main": fire, "follow": fire.addingTimeInterval(300), "fired": now]
        let pending = ["main": fire.addingTimeInterval(60), "extra": fire, "other": fire]
        XCTAssertEqual(ReminderReceipt.missing(expected: expected, pending: pending, now: now), ["follow", "main"])
        XCTAssertEqual(ReminderReceipt.missing(expected: expected, pending: expected, now: now), [])
        let once = ReminderReceipt.snoozeID(for: "test")
        XCTAssertEqual(ReminderReceipt.snoozeID(for: once), once)
    }
}
