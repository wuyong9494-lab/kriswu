import ActivityKit
import UIKit

/// 值遥测（工作到第二天接班时间，默认 8:30）时在锁屏显示倒计时。
/// iPhone 只允许 App 在前台时开始实时活动：值班那天打开一次 App 就会出现；系统最多显示约 8 小时，过后再打开 App 会重新显示。
@MainActor
enum DutyActivityManager {
    struct Target {
        var day: DayKey
        var post: String
        var state: DutyAttributes.ContentState
    }

    /// 现在正在值（或今天要值）的遥测
    static func current(schedule: [DayKey: String], matcher: ShiftMatcher, now: Date = Date()) -> Target? {
        let cal = Calendar.app
        let today = DayKey(date: now, calendar: cal)
        let handover = AppStore.shared.settings.dutyStart
        func isDuty(_ day: DayKey) -> Bool {
            schedule[day].map { WorkloadCounter.isDuty(matcher.displayName($0)) } ?? false
        }
        let yesterday = today.adding(days: -1, calendar: cal)
        let todayHandover = today.date(calendar: cal, hour: handover.hour, minute: handover.minute)
        let day: DayKey
        if isDuty(yesterday), now < todayHandover {
            day = yesterday
        } else if isDuty(today), now >= todayHandover.addingTimeInterval(-30 * 60) {
            // 接班前 30 分钟起启动实时活动，避免凌晨 0 点刚过就提前显示「值班中」
            day = today
        } else {
            return nil
        }
        let next = day.adding(days: 1, calendar: cal)
        // 下班后接着的休息、调休
        var rest: [DayKey] = []
        var d = next
        // 「值班交接前」「调休」也算休息；出差不算
        while rest.count < 3, let raw = schedule[d], SchedulePatterns.isRestDay(raw, matcher: matcher) {
            rest.append(d)
            d = d.adding(days: 1, calendar: cal)
        }
        // 锁屏上的字不会每分钟更新：用「次日」（值班那天的下一天），过了零点也不会错说成「明天」
        let after = rest.isEmpty
            ? "次日 \(handover.text) 下班" + (schedule[next].map { "，次日：\(matcher.displayName($0))" } ?? "")
            : "下班后休息：" + rest.map(\.dateText).joined(separator: "、")
        // 这天的清单（交接前看一眼还差什么，并附带锁屏一键勾选键）
        let tasks = AppStore.shared.liveTaskRecord(on: day)
        let nextEntry = AppStore.shared.nextUndoneTaskEntry(on: day)
        // 下一圈待执行/进行中过境计划（排除 test 行，仅展示未来或进行中圈次）
        let batch = DutyExecutionSource.active(AppStore.shared, now: now)
        let shiftEnd = next.date(calendar: cal, hour: handover.hour, minute: handover.minute)
        let upcoming = PassPlanSchedule.extractUpcomingPasses(
            from: AppStore.shared.activeOrRecentPassPlanRows(now: now),
            referenceDate: now,
            calendar: cal
        ).filter { $0.start < shiftEnd }
        let nextPass = upcoming.first
        return Target(day: day, post: matcher.displayName(schedule[day] ?? "遥测"),
                      state: .init(start: day.date(calendar: cal, hour: handover.hour, minute: handover.minute),
                                   end: next.date(calendar: cal, hour: handover.hour, minute: handover.minute), after: after,
                                   tasksDone: tasks?.done.count, tasksTotal: tasks?.total,
                                   nextTask: nextEntry?.text ?? tasks?.todo.first,
                                   nextTaskGroup: nextEntry?.group, nextTaskKey: nextEntry?.key,
                                   nextPassSatellite: nextPass?.satellite,
                                   nextPassStation: nextPass?.station,
                                   nextPassStart: nextPass?.start,
                                   nextPassEnd: nextPass?.end,
                                   upcomingPassCount: upcoming.isEmpty ? nil : upcoming.count,
                                   passReference: batch?.passReference))
    }

    private static let shownDayKey = "dutyActivityShownDay"
    private static let shownTimeKey = "dutyActivityShownAt"

    private static func clearCooldown() {
        UserDefaults.standard.removeObject(forKey: shownDayKey)
        UserDefaults.standard.removeObject(forKey: shownTimeKey)
    }

    /// End every duty Live Activity immediately (external-account boundary / sign-out).
    static func endAll() {
        clearCooldown()
        for activity in Activity<DutyAttributes>.activities {
            let id = activity.id
            Task { await endActivity(id: id) }
        }
    }

    static func update(schedule: [DayKey: String], matcher: ShiftMatcher, enabled: Bool) {
        // External / guest accounts must never see internal duty countdowns on the Lock Screen.
        guard !WidgetStore.isExternalRestricted else {
            endAll()
            return
        }
        let target = enabled && ActivityAuthorizationInfo().areActivitiesEnabled
            ? current(schedule: schedule, matcher: matcher) : nil
        var showing = false
        var replacedPost = false
        for activity in Activity<DutyAttributes>.activities {
            if let target,
               activity.attributes.day == target.day.description,
               activity.attributes.post == target.post,
               activity.activityState == .active {
                showing = true
                if activity.content.state != target.state {
                    let id = activity.id, state = target.state
                    Task { await updateActivity(id: id, state: state) }
                }
            } else {
                if let target, activity.attributes.day == target.day.description, activity.attributes.post != target.post {
                    replacedPost = true
                }
                let id = activity.id
                Task { await endActivity(id: id) }
            }
        }
        if !enabled || target == nil || replacedPost {
            clearCooldown()
        }
        // 你划掉了就不再弹出来；系统显示满 8 小时收起后，再打开 App 时重新显示（夜里那段也能看到）
        guard let target, !showing, UIApplication.shared.applicationState == .active else { return }
        if UserDefaults.standard.string(forKey: shownDayKey) == target.day.description,
           let shown = UserDefaults.standard.object(forKey: shownTimeKey) as? Date,
           Date().timeIntervalSince(shown) < 8 * 3600 { return }
        if (try? Activity.request(attributes: DutyAttributes(day: target.day.description, post: target.post),
                                  content: ActivityContent(state: target.state, staleDate: target.state.end),
                                  pushType: nil)) != nil {
            // 只有系统确实创建了活动才记展示时间；失败不能阻止之后 8 小时内重试。
            UserDefaults.standard.set(target.day.description, forKey: shownDayKey)
            UserDefaults.standard.set(Date(), forKey: shownTimeKey)
        }
    }

    // Activity handles aren't Sendable. Cross the executor boundary with value
    // data only, then resolve a handle inside the async operation that owns it.
    private nonisolated static func updateActivity(id: String, state: DutyAttributes.ContentState) async {
        guard let activity = Activity<DutyAttributes>.activities.first(where: { $0.id == id }),
              activity.activityState == .active else { return }
        await activity.update(ActivityContent(state: state, staleDate: state.end))
    }

    private nonisolated static func endActivity(id: String) async {
        guard let activity = Activity<DutyAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }
}
