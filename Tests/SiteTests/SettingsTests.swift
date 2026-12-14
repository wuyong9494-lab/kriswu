import XCTest
@testable import ShiftReminder

/// 设置存档：字段分类整理过，存档格式没变——旧存档照样能读，写出去再读回来不丢东西
@MainActor
final class SettingsTests: XCTestCase {
    private func roundTrip(_ s: AppSettings) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
    }

    func testRoundTripKeepsEveryCategory() throws {
        var s = AppSettings()
        // 用户偏好
        s.aliases = ["张三"]
        s.morning = ClockTime(hour: 6, minute: 45)
        s.liveActivity = false
        // 自己记的
        s.dayMemos = ["2026-10-13": "体检"]
        s.taskChecks = ["2026-10-13|组A": ["0.巡检机房"]]
        // 管理员规则
        s.scheduleOnlyMembers = ["李四"]
        s.workloadOverrides = ["李四": ["2026-10-12": "不算"]]
        // 同步得到的数据
        s.restBalance = ["张三": 3]
        s.fixedTelemetryDays = ["2026-10-01"]
        // 同步状态
        s.syncState = .anomaly
        s.syncFailureCount = 2
        // 通知去重
        s.weChatWeekSent = DayKey(year: 2026, month: 10, day: 11)
        s.warnedRestKeys = ["2026-10-12|遥测"]
        // 设备本地
        s.backupFolderName = "iCloud 云盘"
        XCTAssertEqual(try roundTrip(s), s)
    }

    func testOldArchiveStillReads() throws {
        // 早期版本的存档：只有一部分字段，其中一项格式不对
        let json = #"{"aliases":["张三"],"morningEnabled":false,"restBalance":{"张三":4},"syncFailureCount":"坏的"}"#
        let s = AppSettings.load(from: try JSONSerialization.jsonObject(with: Data(json.utf8)))
        XCTAssertEqual(s.aliases, ["张三"])
        XCTAssertFalse(s.morningEnabled)
        XCTAssertEqual(s.restBalance["张三"], 4)
        XCTAssertEqual(s.syncFailureCount, 0)               // 格式不对的这一项用默认值，别的照读
        XCTAssertEqual(s.evening, AppSettings().evening)    // 没有的字段用默认值
        XCTAssertTrue(s.taskChecks.isEmpty)
        // 老用户（填过网址）没有 onboardingDone：不再弹向导
        let old = AppSettings.load(from: ["sourceURL": "http://example.invalid/duty"])
        XCTAssertTrue(old.onboardingDone)
        XCTAssertFalse(AppSettings.load(from: [String: Any]()).onboardingDone)
    }

    func testFieldGroups() {
        let base = AppSettings()
        // 勾清单、同步记录：不用重排提醒，也不用重算统计
        var s = base
        s.taskChecks = ["2026-10-13|组A": ["0.巡检机房"]]
        s.lastBackgroundWake = Date()
        s.lastDesktopHistoryFetch = Date()
        XCTAssertTrue(s.onlyBookkeepingChanged(from: base))
        XCTAssertTrue(s.sameData(as: base))
        // 改提醒时间：要重排提醒
        s.morning = ClockTime(hour: 6, minute: 0)
        XCTAssertFalse(s.onlyBookkeepingChanged(from: base))
        // 管理员规则：影响统计；非管理员改了会被换回原样
        var r = base
        r.scheduleOnlyMembers = ["李四"]
        XCTAssertFalse(r.sameData(as: base))
        XCTAssertEqual(r.keepingAdminFields(of: base), base)
        // 普通设置不受管理员限制
        var p = base
        p.aliases = ["张三"]
        XCTAssertEqual(p.keepingAdminFields(of: p), p)
        XCTAssertEqual(p.keepingAdminFields(of: base), p)
    }

    func testRecordsMoveOutOfSettingsAndLegacyMeetingIgnored() throws {
        // 旧存档：周会、同步记录、清单历史都在设置里；新版只迁移 records，静默忽略旧版周会字段
        let legacy: [String: Any] = [
            "meetingDocURL": "https://www.kdocs.cn/l/abc",
            "meetingMessage": "读到 1 个组",
            "aliases": ["张三"],
            "taskHistory": ["2026-10-13": ["shift": "组A", "done": ["巡检机房"], "todo": [String]()]],
            "changeLog": [["date": 0, "text": "组B → 组D"]],
        ]
        let recordsDict = try XCTUnwrap(LegacySettings.extract(LegacySettings.records, from: legacy))
        let records = TolerantCoding.decode(RecordsState.self, from: recordsDict, defaults: RecordsState())
        XCTAssertEqual(records.taskHistory["2026-10-13"]?.done, ["巡检机房"])
        XCTAssertEqual(records.changeLog.first?.text, "组B → 组D")
        // 设置照读，旧周会字段不影响
        XCTAssertEqual(AppSettings.load(from: legacy).aliases, ["张三"])
        // 一个都没有：不搬
        XCTAssertNil(LegacySettings.extract(LegacySettings.records, from: ["aliases": ["张三"]]))
    }

    func testTolerantDecodingKeepsGoodFields() {
        // 一项格式坏了：只有那一项用默认值
        let stored: [String: Any] = [
            "changeLog": [["date": 0, "text": "组B → 组D"]],
            "syncLog": "坏的",
        ]
        let r = TolerantCoding.decode(RecordsState.self, from: stored, defaults: RecordsState())
        XCTAssertEqual(r.changeLog.first?.text, "组B → 组D")
        XCTAssertEqual(r.syncLog, [])
        // 不是字典：全用默认值
        XCTAssertEqual(TolerantCoding.decode(RecordsState.self, from: "乱的", defaults: RecordsState()), RecordsState())
    }
}
