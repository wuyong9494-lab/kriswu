import Foundation

public struct ClockTime: Hashable, Codable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    public var text: String { String(format: "%02d:%02d", hour, minute) }
}

public struct PlannedNotification: Hashable, Sendable {
    public var id: String
    public var day: DayKey
    public var time: ClockTime
    public var title: String
    public var body: String
    /// 语音播报的文字，例如「今天，组D」
    public var speech: String
}

/// 根据排班计算未来要发的本地通知。
/// iPhone 不允许 App 在后台定时联网，但允许提前登记“到点就弹”的本地通知，
/// 所以每次打开 App / 同步 / 修改排班后，都把接下来几周的提醒全部重新登记一遍。
public struct NotificationPlanner: Sendable {
    public var morning: ClockTime?
    public var evening: ClockTime?
    /// 没有排班的日子是否也提醒（显示“未排班”）。
    public var notifyWhenEmpty: Bool
    public var matcher: ShiftMatcher
    public var calendar: Calendar
    /// 各组工作内容（「组D」→ 说明），有的话写进通知正文
    public var notes: [String: String] = [:]

    /// 每周日晚上预告下周一到周日的安排
    public var weekly = false

    /// 自己给某天写的备注，那天的提醒里带上
    public var memos: [DayKey: String] = [:]

    /// 遥测接班时间和提前多少分钟提醒（0 不提醒）
    public var dutyStart = ClockTime(hour: 8, minute: 30)
    public var dutyLeadMinutes = 0

    /// iOS 最多保留 64 条待发通知；需为 7 条数传计划滚动提醒 + 7 条每日任务截止提醒 + 2 条二次防漏提醒 + 8 条过境倒计时提醒 + 周会/签名到期/同步滞后/即时通知留足配额（34+7+7+3+8+3=62≤64）。
    public static let maxPending = 34

    public init(morning: ClockTime?, evening: ClockTime?, notifyWhenEmpty: Bool,
                matcher: ShiftMatcher, calendar: Calendar = .current) {
        self.morning = morning
        self.evening = evening
        self.notifyWhenEmpty = notifyWhenEmpty
        self.matcher = matcher
        self.calendar = calendar
    }

    /// 旧存档的日期可能没补零；多个字符串归一到同一天时，优先保留界面使用的正规日期键。
    /// 没有正规键时按原键排序取第一条，让恢复结果稳定；无效日期跳过，原备忘内容不改写。
    public static func normalizedMemos(_ stored: [String: String]) -> [DayKey: String] {
        var result: [DayKey: String] = [:]
        for (key, value) in stored.sorted(by: { $0.key < $1.key }) {
            guard let day = DayKey(string: key) else { continue }
            if result[day] == nil || key == day.description { result[day] = value }
        }
        return result
    }

    /// 数传计划只登记下一次提醒；已发日期统一是公历，不能被系统所选的佛历、日本历重新解释。
    /// 保留传入日历的时区，并把公历写进触发组件；now 可注入以核对跨日和已发抑制。
    public static func nextPlanReminderComponents(at time: ClockTime, sentDay: DayKey?, now: Date,
                                                  calendar: Calendar) -> DateComponents {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        var day = DayKey(date: now, calendar: gregorian)
        let todayFire = day.date(calendar: gregorian, hour: time.hour, minute: time.minute)
        if sentDay == day || todayFire <= now { day = day.adding(days: 1, calendar: gregorian) }
        return DateComponents(calendar: gregorian, timeZone: gregorian.timeZone,
                              year: day.year, month: day.month, day: day.day,
                              hour: time.hour, minute: time.minute)
    }

    /// 构造任务截止提醒的公历触发组件（固定公历、显式时区、second = 0），供 App 登记与单测共用。
    public static func taskDeadlineComponents(for day: DayKey, at time: ClockTime, calendar: Calendar) -> DateComponents {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return DateComponents(
            calendar: gregorian,
            timeZone: gregorian.timeZone,
            year: day.year,
            month: day.month,
            day: day.day,
            hour: time.hour,
            minute: time.minute,
            second: 0
        )
    }

    /// 每日未完成任务清单提醒（默认 17:20）：
    /// 为未来 `days` 天中「有待办且尚未全部勾选完成」的日期生成提醒；
    /// 当天全部勾选完成（pending 为空）或已过提醒时刻时自动跳过。
    public static func planTaskDeadlineReminders(
        at time: ClockTime,
        pendingByDay: [DayKey: [String]],
        now: Date,
        days: Int = 7,
        calendar: Calendar
    ) -> [PlannedNotification] {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let today = DayKey(date: now, calendar: gregorian)
        var result: [PlannedNotification] = []
        for offset in 0..<max(0, days) {
            let day = today.adding(days: offset, calendar: gregorian)
            let pending = (pendingByDay[day] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !pending.isEmpty else { continue }
            let fire = day.date(calendar: gregorian, hour: time.hour, minute: time.minute)
            guard fire > now else { continue }
            let preview = pending.prefix(3).map { "· \($0)" }.joined(separator: "\n")
                + (pending.count > 3 ? "\n· 还有 \(pending.count - 3) 项" : "")
            result.append(PlannedNotification(
                id: "task-deadline-\(day.description)",
                day: day,
                time: time,
                title: "⏰ 今日任务尚未完成（还差 \(pending.count) 项）",
                body: "请记得点击完成任务：\n\(preview)",
                speech: "今日任务还有\(pending.count)项未完成，请记得点击完成任务"
            ))
        }
        return result
    }

    public func plan(schedule: [DayKey: String], now: Date, days: Int = 40) -> [PlannedNotification] {
        let today = DayKey(date: now, calendar: calendar)
        var result: [PlannedNotification] = []

        for offset in 0..<days {
            let day = today.adding(days: offset, calendar: calendar)
            if let t = morning, let n = make(kind: "morning", label: "今天", fireDay: day, aboutDay: day, time: t, schedule: schedule) {
                result.append(n)
            }
            if let t = evening, let n = make(kind: "evening", label: "明天", fireDay: day,
                                             aboutDay: day.adding(days: 1, calendar: calendar), time: t, schedule: schedule) {
                result.append(n)
            }
            if let n = dutyLeadMessage(for: day, schedule: schedule) { result.append(n) }
            if weekly, calendar.component(.weekday, from: day.date(calendar: calendar, hour: 12)) == 1,
               let w = weekMessage(on: day, schedule: schedule) {
                // 周日晚上已经有「明天」的提醒：下周安排并进去，同一分钟不响两次
                if let i = result.firstIndex(where: { $0.id == "shift-evening-\(day)" }) {
                    result[i].body += "\n\n" + w.title + "\n" + w.body
                } else {
                    result.append(w)
                }
            }
        }
        return result
            .filter { $0.day.date(calendar: calendar, hour: $0.time.hour, minute: $0.time.minute) > now }
            .sorted { ($0.day, $0.time.hour, $0.time.minute) < ($1.day, $1.time.hour, $1.time.minute) }
            .prefix(Self.maxPending)
            .map { $0 }
    }

    /// 某一天早上（今天的班）或晚上（明天的班）那条提醒的内容；不需要提醒时返回 nil。
    public func message(morning isMorning: Bool, on day: DayKey, schedule: [DayKey: String]) -> PlannedNotification? {
        isMorning
            ? make(kind: "morning", label: "今天", fireDay: day, aboutDay: day, time: morning ?? ClockTime(hour: 0, minute: 0), schedule: schedule)
            : make(kind: "evening", label: "明天", fireDay: day, aboutDay: day.adding(days: 1, calendar: calendar),
                   time: evening ?? ClockTime(hour: 0, minute: 0), schedule: schedule)
    }

    /// 值遥测那天，接班前 dutyLeadMinutes 分钟提醒（提前到前一天也行）
    public func dutyLeadMessage(for day: DayKey, schedule: [DayKey: String]) -> PlannedNotification? {
        guard dutyLeadMinutes > 0, let raw = schedule[day],
              matcher.posts(raw).contains(where: { WorkloadCounter.isDuty(matcher.displayName($0)) }) else { return nil }
        var minutes = dutyStart.hour * 60 + dutyStart.minute - dutyLeadMinutes
        var fireDay = day
        while minutes < 0 { minutes += 24 * 60; fireDay = fireDay.adding(days: -1, calendar: calendar) }
        let lead = dutyLeadMinutes % 60 == 0 ? "\(dutyLeadMinutes / 60) 小时" : "\(dutyLeadMinutes) 分钟"
        return PlannedNotification(
            id: "shift-lead-\(day)",
            day: fireDay,
            time: ClockTime(hour: minutes / 60, minute: minutes % 60),
            title: "📡 \(lead)后接遥测",
            body: "\(Self.dateText(day, calendar: calendar)) \(dutyStart.text) 接班。",
            speech: "\(lead)后接遥测"
        )
    }

    /// 下周预告：fireDay 当天（一般是周日）晚上发，列出之后 7 天的分工。一天都没有数据时返回 nil。
    public func weekMessage(on fireDay: DayKey, schedule: [DayKey: String]) -> PlannedNotification? {
        let days = (1...7).map { fireDay.adding(days: $0, calendar: calendar) }
        guard days.contains(where: { schedule[$0] != nil }) else { return nil }
        let lines = days.map { day -> String in
            let name = schedule[day].map(matcher.displayName) ?? "—"
            return "\(Self.dateText(day, calendar: calendar))  \(name)"
        }
        let first = days[0], last = days[6]
        return PlannedNotification(
            id: "shift-week-\(fireDay)",
            day: fireDay,
            time: evening ?? ClockTime(hour: 20, minute: 0),
            title: "🗓 下周安排（\(first.month)/\(first.day)–\(last.month)/\(last.day)）",
            body: lines.joined(separator: "\n"),
            speech: "下周安排已更新"
        )
    }

    private func make(kind: String, label: String, fireDay: DayKey, aboutDay: DayKey, time: ClockTime,
                      schedule: [DayKey: String]) -> PlannedNotification? {
        let raw = schedule[aboutDay]
        guard raw != nil || notifyWhenEmpty else { return nil }
        let name = raw.map(matcher.displayName) ?? "未排班"
        let emoji = raw.flatMap(matcher.match).map { $0.emoji + " " } ?? ""
        // 排班里写了更多工作内容（如 "白班 门诊二楼"）时，正文里显示原文
        var detail = raw.flatMap { $0.count > name.count ? "\n\($0)" : nil } ?? ""
        for part in name.split(separator: "+") {
            if let note = notes[String(part).filter { !$0.isWhitespace }.uppercased()] { detail += "\n\(part)：\(note)" }
        }
        if let memo = memos[aboutDay], !memo.isEmpty { detail += "\n📝 \(memo)" }
        return PlannedNotification(
            id: "shift-\(kind)-\(fireDay)",
            day: fireDay,
            time: time,
            title: "\(emoji)\(label)：\(name)",
            body: "\(Self.dateText(aboutDay, calendar: calendar))  \(name)\(detail)",
            speech: "\(label)，\(name.replacingOccurrences(of: "+", with: "和"))"
        )
    }

    public static func dateText(_ day: DayKey, calendar: Calendar = .current) -> String {
        let weekday = calendar.component(.weekday, from: day.date(calendar: calendar, hour: 12))
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return "\(day.month)月\(day.day)日 周\(names[weekday - 1])"
    }

    /// 过境前 N 分钟提醒（最多 8 条、仅限未来 24 小时内，避免挤占排班与任务通知配额）。
    public static func planUpcomingPassReminders(
        passes: [UpcomingPass],
        leadMinutes: Int,
        now: Date,
        maxCount: Int = 8,
        calendar: Calendar = .current
    ) -> [PlannedNotification] {
        upcomingSlots(passes: passes, leadMinutes: leadMinutes, now: now, maxCount: maxCount, calendar: calendar)
            .map(\.notification)
    }

    struct PassSlot: Sendable {
        let pass: UpcomingPass
        let fire: Date
        let notification: PlannedNotification
    }

    static func upcomingSlots(passes: [UpcomingPass], leadMinutes: Int, now: Date,
                              maxCount: Int = 8, calendar: Calendar,
                              keepImminent: ((PassSlot) -> Bool)? = nil) -> [PassSlot] {
        guard (1...1440).contains(leadMinutes), maxCount > 0 else { return [] }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let cutoff = now.addingTimeInterval(24 * 3600)
        let minFire = now.addingTimeInterval(15)
        let timeFmt = DateFormatter()
        timeFmt.calendar = gregorian
        timeFmt.timeZone = gregorian.timeZone
        timeFmt.locale = Locale(identifier: "en_US_POSIX")
        timeFmt.dateFormat = "HH:mm"

        var result: [PassSlot] = []
        for pass in passes.sorted(by: { $0.start < $1.start }) {
            guard pass.start <= cutoff else { break }
            // The system trigger stores minutes. Never schedule a rounded time already in the past.
            let intended = pass.start.addingTimeInterval(-Double(leadMinutes * 60))
            let fire = Date(timeIntervalSince1970: floor(intended.timeIntervalSince1970 / 60) * 60)
            guard fire >= minFire || (keepImminent != nil && fire > now) else { continue }
            let comps = gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            guard let y = comps.year, let m = comps.month, let d = comps.day,
                  let h = comps.hour, let min = comps.minute else { continue }
            let orbitSuffix = pass.orbit.isEmpty ? "" : "（圈 \(pass.orbit)）"
            let slot = PassSlot(pass: pass, fire: fire, notification: PlannedNotification(
                id: "pass-upcoming-\(result.count)",
                day: DayKey(year: y, month: m, day: d),
                time: ClockTime(hour: h, minute: min),
                title: "🛰 \(leadMinutes) 分钟后过境：\(pass.satellite)",
                body: "\(pass.station)\(orbitSuffix) · 预计 \(timeFmt.string(from: pass.start)) 开始\(pass.info.isEmpty ? "" : " · \(pass.info)")",
                speech: "\(leadMinutes)分钟后\(pass.satellite)过境"
            ))
            // Do not add a new alert inside the safety interval. A matching
            // system request already in flight still occupies one of eight slots.
            guard fire >= minFire || keepImminent?(slot) == true else { continue }
            result.append(slot)
            if result.count >= maxCount { break }
        }
        return result
    }
}


/// 登记验收要比对标识和时间。同样的条数也可能是旧提醒，已到点的请求可能已被系统移出队列。
public enum ReminderReceipt {
    public static func missing(expected: [String: Date], pending: [String: Date], now: Date) -> [String] {
        expected.compactMap { id, fire -> String? in
            guard fire > now else { return nil }
            guard let registered = pending[id], abs(registered.timeIntervalSince(fire)) < 1 else { return id }
            return nil
        }.sorted()
    }

    public static func snoozeID(for original: String) -> String {
        original.hasPrefix("duty-snooze-") ? original : "duty-snooze-" + original
    }
}
