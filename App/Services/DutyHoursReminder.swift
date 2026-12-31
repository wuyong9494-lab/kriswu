import Foundation
import UserNotifications

/// A personal reminder for the organizer. Never contact staff, put a workbook
/// name on the lock screen, or displace shift alarms to make room.
@MainActor
enum DutyHoursReminder {
    private static let prefix = "department-check."
    private static var center: UNUserNotificationCenter { .current() }
    private static func identifier(_ task: String) -> String {
        prefix + DutyHoursFiles.hash(Data(task.utf8))
    }
    static func pending(_ task: String) async -> Date? {
        let id = identifier(task)
        let request = await center.pendingNotificationRequests().first { $0.identifier == id }
        return (request?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
    }
    static func cancel(_ task: String) {
        let id = identifier(task)
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
    static func clearAfterSignOut() {
        Task {
            let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            let sent = await center.deliveredNotifications().map { $0.request.identifier }.filter { $0.hasPrefix(prefix) }
            center.removeDeliveredNotifications(withIdentifiers: sent)
        }
    }

    static func set(_ task: DutyHoursCollection, hours: Int, allowed: @MainActor () -> Bool) async throws -> Date {
        typealias Problem = DutyHoursConnection.Problem
        guard allowed(), let date = DutyHoursBrief.reminderDate(deadline: task.deadline, hours: hours) else {
            throw Problem(errorDescription: "已经过了所选的提醒时间，请改选更晚的时间。")
        }
        guard await NotificationService.requestAuthorization() else {
            throw Problem(errorDescription: "未开启通知，请在系统设置中允许值班提醒通知。")
        }
        let existing = await center.pendingNotificationRequests()
        let id = identifier(task.id)
        guard existing.count < 56 || existing.contains(where: { $0.identifier == id }) else {
            throw Problem(errorDescription: "设备待发通知较多，未添加提醒，现有值班闹钟保持不变。")
        }
        guard allowed(), date > Date(), !Task.isCancelled else { throw CancellationError() }
        let content = UNMutableNotificationContent()
        content.title = "工作台提醒"
        content.body = "请打开部门周工作台，核对收集进度。"
        content.sound = .default
        content.userInfo = ["route":"weeklyPlanner"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let parts = calendar.dateComponents([.calendar,.timeZone,.year,.month,.day,.hour,.minute,.second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        do { try await center.add(.init(identifier: id, content: content, trigger: trigger)) }
        catch { throw Problem(errorDescription: "系统未能保存提醒，请稍后重试。") }
        let result = await pending(task.id)
        guard allowed() else { cancel(task.id); throw CancellationError() }
        guard let result, abs(result.timeIntervalSince(date)) < 2 else {
            throw Problem(errorDescription: "未能确认系统提醒时间，请重新核对。")
        }
        return result
    }
}
