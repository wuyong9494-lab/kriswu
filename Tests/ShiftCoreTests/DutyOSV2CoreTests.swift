import XCTest
@testable import ShiftCore

final class DutyOSV2CoreTests: XCTestCase {
    private let m = ShiftMatcher(types: ShiftType.defaults)
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    private func d(_ year: Int = 2026, _ month: Int = 10, _ day: Int) -> DayKey {
        DayKey(year: year, month: month, day: day)
    }

    // MARK: - Swap 2.0 (未来日期窗口、未排班日、遥测2-3天休、调度资质、双向还班、30天滚动公平)

    func testSwap2FutureDateAndActiveWindow() {
        // 2026-10-12 (周一) 是 today，目标换班日是 2026-10-20 (周二，+8天)
        // 老员工「已离职」只在 9月出现过 -> 应被过滤；「经理」onDuty=false -> 应被过滤
        // 「张三」10/19 有遥测 -> 10/20 处于遥测后2天休息内，不能顶班
        // 「李四」10/20 是空闲，且 10/19 无遥测 -> 推荐顶班
        // 「王五」10/20 出差 -> 排除
        // 「赵六」10/21 有遥测 -> 如果 10/20 帮我值遥测，会导致 10/21 连值/无休 -> 排除或高冲突
        let today = d(2026, 10, 12)
        let target = d(2026, 10, 20)
        var roster: Roster = [
            "我": [d(2026, 10, 15): "组A", target: "遥测", d(2026, 10, 26): "休息"],
            "已离职": [d(2026, 9, 1): "组A", d(2026, 9, 5): "遥测"],
            "经理": [d(2026, 10, 12): "组A", d(2026, 10, 13): "组B"],
            "领导": [d(2026, 10, 12): "组A", d(2026, 10, 14): "遥测"],
            "张三": [d(2026, 10, 19): "遥测", d(2026, 10, 14): "组B"],
            "李四": [d(2026, 10, 14): "组A", d(2026, 10, 15): "遥测", d(2026, 10, 26): "遥测"],
            "王五": [d(2026, 10, 14): "组C", target: "出差"],
            "赵六": [d(2026, 10, 14): "组D", d(2026, 10, 21): "遥测"],
        ]
        let sitePeople: [String: SiteAPI.Person] = [
            "经理": SiteAPI.Person(onDuty: false),
            "李四": SiteAPI.Person(onDuty: true),
            "张三": SiteAPI.Person(onDuty: true),
        ]
        let profiles: [PersonProfile] = [
            PersonProfile(name: "领导", spans: [RoleSpan(from: nil, role: .leader)])
        ]
        let published: Set<DayKey> = [d(2026, 10, 12), d(2026, 10, 14), d(2026, 10, 15), d(2026, 10, 19), target, d(2026, 10, 21), d(2026, 10, 26)]
        let options = SwapFinder.candidates(
            day: target, myPost: "遥测", mine: roster["我"]!, roster: roster, records: [],
            matcher: m, isMe: { $0 == "我" }, calendar: cal,
            today: today, publishedDays: published, profiles: profiles, sitePeople: sitePeople)

        let names = options.map(\.name)
        XCTAssertFalse(names.contains("已离职"), "超过活跃窗口的老员工应过滤")
        XCTAssertFalse(names.contains("经理"), "onDuty=false 的人员应过滤")
        XCTAssertFalse(names.contains("领导"), "leader 档案角色应过滤")
        XCTAssertFalse(names.contains("张三"), "前一天值过遥测处于法定休息内不能顶班")
        XCTAssertFalse(names.contains("王五"), "当天出差不能顶班")
        XCTAssertFalse(names.contains("赵六"), "帮我值10/20遥测后，10/21-22处于法定休息却已排遥测，应排除")
        XCTAssertTrue(names.contains("李四"), "李四当天空闲且前后安全，应入围候选")

        // 确认双向还班日：李四 10/26 有遥测，我 10/26 休息，应出现在 returnDays 中
        let lisi = options.first { $0.name == "李四" }
        XCTAssertNotNil(lisi)
        XCTAssertTrue(lisi!.returnDays.contains(d(2026, 10, 26)), "应推荐李四后续的遥测日作为互换还班日")
        XCTAssertFalse(lisi!.isUnpublishedDay)

        // 进一步测试：如果 target 之前有可还班日（例如 10/16 在 today 之后、target 之前）
        roster["李四"]?[d(2026, 10, 16)] = "遥测"
        let optsBidirectional = SwapFinder.candidates(
            day: target, myPost: "遥测", mine: roster["我"]!, roster: roster, records: [],
            matcher: m, isMe: { $0 == "我" }, calendar: cal,
            today: today, publishedDays: published.union([d(2026, 10, 16)]), profiles: profiles, sitePeople: sitePeople)
        let lisi2 = optsBidirectional.first { $0.name == "李四" }!
        XCTAssertTrue(lisi2.returnDays.contains(d(2026, 10, 16)), "双向还班应支持在 target 之前（>= today）提前还班")
    }

    func testSwap2DispatchQualificationAndUnpublishedDay() {
        let today = d(2026, 10, 12)
        let target = d(2026, 10, 25) // 未发布日
        let roster: Roster = [
            "我": [target: "调度"],
            "老调度": [d(2026, 10, 10): "调度", d(2026, 10, 13): "组A"],
            "新人": [d(2026, 10, 10): "组B", d(2026, 10, 13): "组C"],
        ]
        let published: Set<DayKey> = [d(2026, 10, 10), d(2026, 10, 13)]
        let options = SwapFinder.candidates(
            day: target, myPost: "调度", mine: roster["我"]!, roster: roster, records: [],
            matcher: m, isMe: { $0 == "我" }, calendar: cal,
            today: today, publishedDays: published)
        XCTAssertEqual(options.map(\.name), ["老调度"], "换调度岗应只推荐具备调度资质的同事")
        XCTAssertEqual(options.first?.isUnpublishedDay, true, "目标日不在 publishedDays 内应标记 isUnpublishedDay")
    }

    func testSwap2IntelligenceMessageUsesBeijingWeekday() {
        let target = d(2026, 10, 19) // 2026-10-19 是周一
        let msg = DutyIntelligenceEngine.buildSwapMessage(
            day: target, myPostDisplay: "遥测", candidateName: "李四",
            returnDay: d(2026, 10, 24), returnPostDisplay: "遥测")
        XCTAssertTrue(msg.contains("李四"))
        XCTAssertTrue(msg.contains("10月19日（周一）"))
        XCTAssertTrue(msg.contains("10月24日（周六）"))
    }

    // MARK: - Roster, GroupNotes, Provenance, RestBalance, APIDiscovery

    func testRosterFixesSurnameNegativeRestAndProtected4CharName() {
        // 1. 「班超」「休宁」「假山」等姓氏不被 1 字岗位误杀
        let names = RosterExtractor.names(inCell: "班超(3)、林峰(-1)、休宁(0)", matcher: m)
        XCTAssertEqual(names, ["班超", "林峰", "休宁"])

        // 2. 负待休保留
        let balances = RosterExtractor.restBalances("班超(3)、林峰(-1)、休宁(0)", matcher: m)
        XCTAssertEqual(balances["班超"], 3)
        XCTAssertEqual(balances["林峰"], -1)
        XCTAssertEqual(balances["休宁"], 0)

        let fromHistory = RestBalanceHistory.fromTable("2026-10-12\t林峰(-2) 班超(4)", reference: d(2026, 10, 12), matcher: m)
        XCTAssertEqual(fromHistory["林峰"]?[d(2026, 10, 12)], -2)
        XCTAssertEqual(fromHistory["班超"]?[d(2026, 10, 12)], 4)

        // 3. 已知或连续 >=3 天出现的 4 字名字不会被拆成两个 2 字人名
        let fourCharRoster: Roster = [
            "张三": [d(2026, 10, 1): "组A"],
            "李四": [d(2026, 10, 1): "组B"],
            "张三李四": [d(2026, 10, 2): "组C", d(2026, 10, 3): "组D", d(2026, 10, 4): "组E"],
        ]
        let kept = RosterExtractor.splitJoinedNames(fourCharRoster)
        XCTAssertNotNil(kept["张三李四"], "连续出现 >=3 个独立日期的 4 字名应受保护不被误拆")
    }

    func testGroupNotesFormattingStrikeThroughDiffAndJSONGuard() {
        // 1. 嵌套删除线 + 残留「/」清理 + 上午可做/下午可做分段
        let html = """
        <table><tr><td>组A</td><td>●早8点核对<span style="text-decoration:line-through"><b>高分01</b></span> / 高分02。上午可做：1.巡检 下午可做：2.汇总</td></tr></table>
        """
        let notes = GroupNotes.fromDesktopHTML(html)
        let a = notes["组A"] ?? ""
        XCTAssertFalse(a.contains("高分01"), "嵌套 <b> 的 line-through 必须剥除")
        let lines = GroupNotes.displayLines(a)
        XCTAssertTrue(lines.contains(where: { $0.hasPrefix("上午可做：") }))
        XCTAssertTrue(lines.contains(where: { $0.hasPrefix("下午可做：") }))
        XCTAssertFalse(lines.contains(where: { $0.hasPrefix("/") || $0.hasPrefix("• /") }))

        // 2. JSON 纯人名列表不误当组别说明
        let nameListJSON = #"[{"group":"组A","members":"何强(4)、郭峰(2)、王芳(1)"},{"group":"组B","members":"张伟(3)、李娜(2)、陈静(1)"}]"#
        XCTAssertTrue(GroupNotes.fromJSON(nameListJSON, matcher: m).isEmpty)

        // 3. 行级 Diff 高亮（unchanged / changed / added / removed）
        let oldNote = "• 早8点核对高分01和02\n• 上午核对05星状态\n• 下午提交老报表"
        let newNote = "• 早8点核对高分01和03\n• 上午核对05星状态\n• 晚上增加09星备份"
        let diff = GroupNotes.diff(old: oldNote, new: newNote)
        XCTAssertTrue(diff.contains(where: { $0.kind == .unchanged && $0.text.contains("05星") }))
        XCTAssertTrue(diff.contains(where: { $0.kind == .changed && $0.text.contains("03") && ($0.previous?.contains("02") ?? false) }))
        XCTAssertTrue(diff.contains(where: { $0.kind == .added && $0.text.contains("09星") }))
        XCTAssertTrue(diff.contains(where: { $0.kind == .removed && $0.text.contains("老报表") }))

        // 4. 分组小标题（如「新星规划：」「常规规划：」）绝不粘连在上一条卫星列表行尾，必须独立成行且同步拆分待办清单
        let rawGroupD = "下午可做：●JLGF07D01/D02/D03/D04●E01/E02/E03/E04 新星规划：●JLGF07F01/02/03/04/05/06/07/08"
        XCTAssertEqual(GroupNotes.displayLines(rawGroupD), [
            "下午可做：",
            "• JLGF07D01/D02/D03/D04",
            "• E01/E02/E03/E04",
            "新星规划：",
            "• JLGF07F01/02/03/04/05/06/07/08",
        ])
        let gluedNoSpace = "下午可做：●E01/E02/E03/E04新星规划：●JLGF07F01/02"
        XCTAssertEqual(GroupNotes.displayLines(gluedNoSpace), [
            "下午可做：",
            "• E01/E02/E03/E04",
            "新星规划：",
            "• JLGF07F01/02",
        ])
        XCTAssertEqual(TaskList.items(from: rawGroupD), [
            "下午可做：JLGF07D01/D02/D03/D04、E01/E02/E03/E04",
            "新星规划：JLGF07F01/02/03/04/05/06/07/08",
        ])

        // 5. 组内工作内容是 2 条时，即使句内带「。」「；」或多颗「●」，今日计划也保持 2 条不拆成 3 条或更多
        let twoSections = "上午可做：●(保证每日指令发送与遥测)（周六两天）●/平台02A02/平台02A03星（周六两天） 下午可做：●GF03A（无任务时发两圈假令遥测）"
        XCTAssertEqual(TaskList.items(from: twoSections), [
            "上午可做：(保证每日指令发送与遥测)（周六两天）、平台02A02/平台02A03星（周六两天）",
            "下午可做：GF03A（无任务时发两圈假令遥测）",
        ])
        let twoPlainLinesWithPunctuation = "核对高分02星轨迹。注意检查电源状态。\n确认下传任务；填写当日值班日志。"
        XCTAssertEqual(TaskList.items(from: twoPlainLinesWithPunctuation), [
            "核对高分02星轨迹。注意检查电源状态",
            "确认下传任务；填写当日值班日志",
        ])
    }

    func testProvenanceMergeAndNextHotMinInterval() {
        // 1. 复合「组A+出差」在电脑版没出差列且 authoritativeLeave=false 时不被抹掉出差
        let day = d(2026, 10, 15)
        let existing: Roster = ["张三": [day: "组A+出差"]]
        let incomingDesktop: Roster = ["张三": [day: "组A"]]
        let merged = RosterMerger.merge(
            old: existing, oldSources: [:], new: incomingDesktop, source: "desktop", at: Date(),
            carriesLeave: true, carriedKinds: ["休息"], today: day, authoritativeLeave: false, matcher: m)
        XCTAssertEqual(merged.roster["张三"]?[day], "组A+出差")

        // 2. 权威接口 authoritativeLeave=true 时，出差取消应同步清掉
        let mergedAuth = RosterMerger.merge(
            old: existing, oldSources: [:], new: incomingDesktop, source: "sync", at: Date(),
            carriesLeave: true, carriedKinds: ["休息", "出差"], today: day, authoritativeLeave: true, matcher: m)
        XCTAssertEqual(mergedAuth.roster["张三"]?[day], "组A")

        // 3. PublishPattern.nextHot 至少距 now >= 30 分钟，防止 0 秒后台死循环
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 15, minute: 0))!
        let sample1 = cal.date(from: DateComponents(year: 2026, month: 10, day: 8, hour: 15, minute: 5))!
        let sample2 = cal.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 15, minute: 5))!
        let next = PublishPattern.nextHot(after: now, times: [sample1, sample2], calendar: cal)
        XCTAssertNotNil(next)
        XCTAssertGreaterThanOrEqual(next!.timeIntervalSince(now), 30 * 60)
    }

    func testDateShifterSkipsCacheBustersAndHandlesEncodedSlashes() {
        let req = CapturedRequest(
            url: "https://duty.example.com/api/list?date=2026%2F10%2F12&_t=1728700000&ts=1728700001",
            method: "GET",
            requestBody: nil,
            status: 200,
            body: "{}"
        )
        let shifted = req.shifted(days: 7)
        XCTAssertTrue(shifted.url.contains("2026%2F10%2F19") || shifted.url.contains("2026/10/19"))
        XCTAssertTrue(shifted.url.contains("_t=1728700000"), "cache-buster _t 不应被当成日期平移")
        XCTAssertTrue(shifted.url.contains("ts=1728700001"), "cache-buster ts 不应被当成日期平移")
    }

    // MARK: - Holidays Override, LeavePlanner Bridges, TaskList StableKey, TurnInfo, WeChatSchedule

    func testDownloadedHolidaysOverrideBuiltInYear() {
        let savedOff = ChinaHolidays.downloadedOff
        let savedWork = ChinaHolidays.downloadedWork
        defer {
            ChinaHolidays.downloadedOff = savedOff
            ChinaHolidays.downloadedWork = savedWork
        }
        // 假设 2026 下载表仅包含 2026-01-01，则原本内置的 2026-05-01 不再沿用硬编码表
        ChinaHolidays.downloadedOff = ["2026-01-01"]
        ChinaHolidays.downloadedWork = []
        XCTAssertTrue(ChinaHolidays.isHoliday(d(2026, 1, 1)))
        XCTAssertFalse(ChinaHolidays.isHoliday(d(2026, 5, 1)))
    }

    func testLeavePlannerBridgeSuggestionsAndTaskStableKey() {
        // 2026-09-25..27 中秋(周五-周日)，2026-10-01..07 国庆 -> 9/28-9/30 仅请3天可连休13天！
        let bridges = LeavePlanner.bridgeSuggestions(
            from: d(2026, 9, 1), horizonDays: 60,
            mine: [:], published: [], matcher: m, maxNeedDays: 4, calendar: cal)
        XCTAssertFalse(bridges.isEmpty)
        let top = bridges[0]
        XCTAssertGreaterThanOrEqual(top.totalDays, 7)
        XCTAssertLessThanOrEqual(top.needDays.count, 4)

        // TaskList 稳定键不随列表插入顺序变化
        let k1 = TaskList.stableKey(group: "组A", item: "核对高分02星")
        let k2 = TaskList.stableKey(group: "组A", item: "核对高分02星。")
        XCTAssertEqual(k1, k2)
        let keyed = TaskList.keyedItems(group: "组A", from: "1. 核对数据；2. 核对数据")
        XCTAssertEqual(keyed.count, 2)
        XCTAssertNotEqual(keyed[0].key, keyed[1].key)
    }

    func testTurnInfoLineAwareAndNeverReturnsPastDate() {
        // 构造两条线（研发/生产），验证 turnInfo 只返回 >= today 的日期且给出同线排队人数
        let today = d(2026, 10, 15)
        let people: [String: SiteAPI.Person] = [
            "甲": SiteAPI.Person(onDuty: true, category: "生产"),
            "乙": SiteAPI.Person(onDuty: true, category: "生产"),
            "丙": SiteAPI.Person(onDuty: true, category: "研发"),
        ]
        let roster: Roster = [
            "甲": [d(2026, 10, 10): "遥测", d(2026, 10, 16): "遥测"],
            "乙": [d(2026, 10, 11): "遥测", d(2026, 10, 18): "遥测"],
            "丙": [d(2026, 10, 12): "遥测", d(2026, 10, 17): "遥测"],
        ]
        var rot = SchedulePatterns.Rotation(
            post: "遥测", order: ["甲", "丙", "乙"], slots: 10, matched: 8, strictMatched: 7,
            deferrals: [], exceptions: [], forecast: [], cycleDays: 3)
        rot.lineOrders = ["生产": ["甲", "乙"], "研发": ["丙"]]

        let info = SchedulePatterns.turnInfo(for: "乙", rotation: rot, roster: roster, today: today, matcher: m, people: people)
        XCTAssertNotNil(info)
        XCTAssertEqual(info?.line, "生产")
        XCTAssertEqual(info?.nextDay, d(2026, 10, 18))
        XCTAssertEqual(info?.scheduled, true)
        XCTAssertEqual(info?.aheadInLine, ["甲"], "同线排在乙前面只有甲，不含研发线的丙")
        XCTAssertEqual(info?.peopleAhead, 1)
    }

    func testWeChatDailyDueDoesNotSendMorningAfterEveningSent() {
        let am = ClockTime(hour: 7, minute: 30)
        let pm = ClockTime(hour: 20, minute: 30)
        let eveningNow = cal.date(from: DateComponents(year: 2026, month: 10, day: 13, hour: 21, minute: 0))!
        // 晚上已经发过，即使早上没发过，21:00 也不应补发早上提醒
        let due = WeChatSchedule.dailyDue(
            now: eveningNow, today: d(2026, 10, 13),
            morning: am, evening: pm, morningSent: nil, eveningSent: d(2026, 10, 13), calendar: cal)
        XCTAssertNil(due)
    }

    func testSiteAPINoticesRejectsScheduleAndPersonRows() {
        let fake = """
        {"rows":[
          {"date":"2026-10-15","telemetry":"张三","text":"这是一段超过十二个字的排班备注不该进公告"},
          {"name":"张三","onDuty":1,"text":"这是一段超过十二个字的人员说明不该进公告"},
          {"text":"国庆值班调休安排通知：请提前在系统提交申请","hidden":0}
        ]}
        """
        let r = SiteAPI.parse([fake], reference: d(2026, 10, 15), matcher: m)
        XCTAssertEqual(r.notices, ["国庆值班调休安排通知：请提前在系统提交申请"])
    }

    // MARK: - Plan B 深度排雷与高价值打磨核心单测

    func testRosterMergerPreservesBusinessTripWhenNonAuthoritativeHistoryHasLeave() {
        let day = d(2026, 10, 20)
        let existing: Roster = [
            "张三": [day: "出差"],
            "李四": [day: "组A+出差"],
            "王五": [day: "请假"],
        ]
        // 桌面历史回看包含一条「请假」（但 authoritativeLeave == false），绝不能把别人的「出差」抹掉
        let incoming: Roster = [
            "张三": [:],
            "李四": [day: "组A"],
            "王五": [day: "请假"],
        ]
        let merged = RosterMerger.merge(
            old: existing,
            oldSources: [:],
            new: incoming,
            source: "desktop",
            at: Date(),
            carriesLeave: true,
            carriedKinds: ["请假"],
            today: day,
            authoritativeLeave: false,
            matcher: m
        )
        XCTAssertEqual(merged.roster["张三"]?[day], "出差", "历史同步含请假时不得误删同事的出差记录")
        XCTAssertEqual(merged.roster["李四"]?[day], "组A+出差", "复合班次中的出差也应保留")
        XCTAssertEqual(merged.roster["王五"]?[day], "请假")
    }

    func testHolidayInputRejectsInvalidNonLeapDate() {
        // 2026 不是闰年，2月29日应被 DayKey.isValid 拦截，整句判为无法解析（skipped）而非静默回滚成 3月1日
        let res = HolidayInput.parse("2026-02-28 放假\n2026-02-29 放假\n2026-03-01 放假", reference: d(2026, 2, 1), calendar: cal)
        XCTAssertEqual(res.off, [d(2026, 2, 28), d(2026, 3, 1)])
        XCTAssertEqual(res.skipped, ["2026-02-29 放假"])
    }

    func testDutyForecasterIncludesTodayAsScheduled() {
        let today = d(2026, 10, 15)
        let roster: Roster = [
            "张三": [d(2026, 10, 1): "遥测", today: "遥测"],
            "李四": [d(2026, 10, 5): "遥测", d(2026, 10, 18): "遥测"],
        ]
        let list = DutyForecaster.forecast(roster: roster, today: today, matcher: m, calendar: cal)
        let zhang = list.first { $0.name == "张三" }
        XCTAssertEqual(zhang?.scheduled, today, "今天已排遥测必须出现在 scheduled 中")
        XCTAssertEqual(zhang?.predicted, today, "今天已排遥测的 predicted 应直接为 today")
        XCTAssertEqual(zhang?.last, d(2026, 10, 1), "last 仅记录 today 之前的最近一次")
        XCTAssertEqual(zhang?.count, 2)
    }

    func testNotificationPlannerRespectsSafeBudgetBelow64() {
        XCTAssertLessThanOrEqual(NotificationPlanner.maxPending, 48, "主通知预算应留足余量，避免叠加过境/周会通知突破 iOS 64 条上限")
    }

    func testHolidayDutyStatsCountsAttendanceOverrides() {
        let prevOverrides = WorkloadCounter.overrides
        defer { WorkloadCounter.overrides = prevOverrides }
        // 2026-10-01、2026-10-02 为国庆法定假日
        let oct1 = d(2026, 10, 1)
        let oct2 = d(2026, 10, 2)
        let roster: Roster = [
            "张三": [oct1: "遥测", oct2: "休息"],
        ]
        WorkloadCounter.overrides = [
            "张三": [oct2: WorkloadCounter.Kind.attendance.rawValue],
        ]
        let stats = HolidayDutyStats.count(
            roster: roster,
            days: [oct1, oct2],
            matcher: m
        )
        let zhang = stats.first { $0.name == "张三" }
        XCTAssertEqual(zhang?.dutyDays, 1)
        XCTAssertEqual(zhang?.workDays, 2, "手动标为 attendance（上班不算工作量）也应计入节假日上班天数")
    }

    func testGroupNotesDesktopHTMLStripsCommentsAndAllowsShortNotes() {
        let html = """
        <table>
          <tr>
            <td>组A</td>
            <td><!-- 过期注释不应被读出 -->常规巡检</td>
            <td><!-- 隐藏备注 -->双岗确认</td>
          </tr>
        </table>
        """
        let parsed = GroupNotes.fromDesktopHTML(html)
        let noteA = parsed["组A"] ?? ""
        XCTAssertTrue(noteA.contains("常规巡检"), "4 字有效说明不应因 minLength 被丢弃")
        XCTAssertTrue(noteA.contains("双岗确认"))
        XCTAssertFalse(noteA.contains("过期注释"), "HTML 注释必须被剥离")
        XCTAssertFalse(noteA.contains("隐藏备注"))
    }

    func testGroupNotesFingerprintSeverityHistoryAndSearch() {
        let oldNote = "• 常规巡检\n• E01 任务"
        let whitespaceOnly = "  ● 常规巡检  \n  ●  E01 任务 "
        XCTAssertEqual(GroupNotes.normalizedFingerprint(oldNote), GroupNotes.normalizedFingerprint(whitespaceOnly))
        XCTAssertEqual(GroupNotes.classifyChange(old: oldNote, new: whitespaceOnly).severity, .none)

        let normalUpdate = "• 常规巡检\n• E01/E02 任务"
        XCTAssertEqual(GroupNotes.classifyChange(old: oldNote, new: normalUpdate).severity, .normal)

        let urgentUpdate = "• 常规巡检\n• E01/E02 任务\n\(GroupNotes.cautionMarker)\n严禁单人操作，发射窗口双岗值守"
        let cls = GroupNotes.classifyChange(old: oldNote, new: urgentUpdate)
        XCTAssertEqual(cls.severity, .highPriority)
        XCTAssertTrue(cls.keywords.contains("严禁"))
        XCTAssertTrue(cls.keywords.contains("双岗"))

        // 记录历史：相同指纹去重，上限 30 条，支持关键词跨组搜索
        var hist: [GroupNoteSnapshot] = []
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        for i in 0..<35 {
            hist = GroupNotes.recordHistory(
                existing: hist,
                group: "组A",
                old: i == 0 ? nil : "• 任务\(i - 1)",
                new: "• 任务\(i)" + (i == 34 ? " 新星规划发射双岗" : ""),
                at: base.addingTimeInterval(Double(i) * 3600),
                limit: 30
            )
        }
        XCTAssertEqual(hist.count, 30, "历史快照上限应截断为 30 条")
        // 相同内容不重复入库
        let deduped = GroupNotes.recordHistory(existing: hist, group: "组A", old: nil, new: " ● 任务34 新星规划发射双岗 ", at: base.addingTimeInterval(40 * 3600), limit: 30)
        XCTAssertEqual(deduped.count, 30)
        XCTAssertEqual(deduped.first?.recordedAt, hist.first?.recordedAt)

        let found = GroupNotes.searchHistory(["组A": hist], query: "新星规划")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.severity, .highPriority)
    }

    func testWuMindDutyQueryEngineValidatesDatesAndInfersNearestYear() {
        let dec28 = d(2026, 12, 28)
        let now = dec28.date(calendar: cal, hour: 12)
        let (jan2, isTodayJan2) = WuMindDutyQueryEngine.resolveBusinessDate(in: "1月2日谁值遥测", now: now, calendar: cal)
        XCTAssertEqual(jan2, d(2027, 1, 2), "12 月底查询 1 月 2 日应自动推断为次年 1 月")
        XCTAssertFalse(isTodayJan2)

        let (invalid, isTodayInvalid) = WuMindDutyQueryEngine.resolveBusinessDate(in: "2026-02-30谁值班", now: now, calendar: cal)
        XCTAssertEqual(invalid, dec28, "非法日期 2026-02-30 应被忽略并回退到今日")
        XCTAssertTrue(isTodayInvalid)

        let (invalidMD, isTodayInvalidMD) = WuMindDutyQueryEngine.resolveBusinessDate(in: "2月30日谁值班", now: now, calendar: cal)
        XCTAssertEqual(invalidMD, dec28, "非法日期 2月30日 应被忽略并回退到今日")
        XCTAssertTrue(isTodayInvalidMD)
    }

    func testTaskDeadlineReminderPlansOnlyUncheckedFutureDays() {
        let day1 = d(2026, 12, 14)
        let day2 = d(2026, 12, 15)
        let day3 = d(2026, 12, 16)
        let deadline = ClockTime(hour: 17, minute: 20)

        // 1. 16:00 时尚未完成 2 项 → 今天 17:20 自动提醒，明天全完不提醒，后天未完提醒
        let beforeDeadline = day1.date(calendar: cal, hour: 16, minute: 0)
        let planned = NotificationPlanner.planTaskDeadlineReminders(
            at: deadline,
            pendingByDay: [
                day1: ["下午可做：JLGF07D01", "新星规划：JLGF07F01"],
                day2: [],
                day3: ["核对数传计划"],
            ],
            now: beforeDeadline,
            days: 7,
            calendar: cal
        )
        XCTAssertEqual(planned.map(\.id), ["task-deadline-2026-12-14", "task-deadline-2026-12-16"])
        XCTAssertEqual(planned[0].time, deadline)
        XCTAssertTrue(planned[0].title.contains("还差 2 项"))
        XCTAssertTrue(planned[0].body.contains("点击完成任务"))

        // 2. 今天任务已全部点击完成（pending 为空）→ 今天不再提醒，仅保留后天
        let afterDone = NotificationPlanner.planTaskDeadlineReminders(
            at: deadline,
            pendingByDay: [day1: [], day3: ["核对数传计划"]],
            now: beforeDeadline,
            days: 7,
            calendar: cal
        )
        XCTAssertEqual(afterDone.map(\.id), ["task-deadline-2026-12-16"])

        // 3. 已过今天 17:20（17:25）→ 跳过今天，保留未来日期
        let afterDeadline = day1.date(calendar: cal, hour: 17, minute: 25)
        let skippedToday = NotificationPlanner.planTaskDeadlineReminders(
            at: deadline,
            pendingByDay: [day1: ["未勾任务"], day3: ["核对数传计划"]],
            now: afterDeadline,
            days: 7,
            calendar: cal
        )
        XCTAssertEqual(skippedToday.map(\.id), ["task-deadline-2026-12-16"])

        // 4. 校验 64 条系统通知红线（34 主提醒 + 7 数传滚动 + 7 任务截止 + 3 系统 + 8 过境倒计时 + 3 延后/二次提醒 = 62 <= 64）
        XCTAssertEqual(NotificationPlanner.maxPending, 34)
        XCTAssertLessThanOrEqual(NotificationPlanner.maxPending + 7 + 7 + 3 + 8 + 3, 64)
    }

    func testTaskDeadlineComponentsAndBoundary() {
        let day = d(2026, 12, 21)
        let deadline = ClockTime(hour: 17, minute: 20)

        // 1. 即使传入佛历与指定时区，触发组件也固定为公历、保留时区且 second == 0
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let comps = NotificationPlanner.taskDeadlineComponents(for: day, at: deadline, calendar: buddhist)
        XCTAssertEqual(comps.calendar?.identifier, .gregorian)
        XCTAssertEqual(comps.timeZone?.identifier, "Asia/Shanghai")
        XCTAssertEqual(comps.year, 2026)
        XCTAssertEqual(comps.month, 12)
        XCTAssertEqual(comps.day, 21)
        XCTAssertEqual(comps.hour, 17)
        XCTAssertEqual(comps.minute, 20)
        XCTAssertEqual(comps.second, 0)

        // 2. 1 秒边界：17:19:59 仍登记今天，17:20:00 整点跳过今天
        let oneSecondBefore = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 17, minute: 19, second: 59))!
        let exactDeadline = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 17, minute: 20, second: 0))!
        let pending: [DayKey: [String]] = [day: ["核对遥测清单"], day.adding(days: 1, calendar: cal): ["明日待办"]]

        let plannedBefore = NotificationPlanner.planTaskDeadlineReminders(
            at: deadline,
            pendingByDay: pending,
            now: oneSecondBefore,
            days: 7,
            calendar: cal
        )
        XCTAssertEqual(plannedBefore.map(\.id), ["task-deadline-2026-12-21", "task-deadline-2026-12-22"])

        let plannedExact = NotificationPlanner.planTaskDeadlineReminders(
            at: deadline,
            pendingByDay: pending,
            now: exactDeadline,
            days: 7,
            calendar: cal
        )
        XCTAssertEqual(plannedExact.map(\.id), ["task-deadline-2026-12-22"])
    }
}
