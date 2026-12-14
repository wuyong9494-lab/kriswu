#if canImport(ActivityKit)
import ActivityKit
#endif
import AppIntents
import Foundation
import WidgetKit

/// 工作留痕的快捷入口：控制中心、操作按钮、快捷指令、Siri、小组件都用这几个动作。
/// App 和小组件里都编进了这份代码；动作先把「要做什么」写进 App Group，再打开 App，App 打开后接着做。
enum CaptureAction: String, Codable {
    case photo, record, note
    /// 拍数传计划：打开「发数传计划」直接进扫描
    case plan
    /// 立即同步排班（供控制中心按钮打开 App 立即刷新）
    case sync

    var url: URL { URL(string: "shiftreminder://capture/\(rawValue)")! }
}

enum PendingCapture {
    private static let key = "pendingCapture"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: WidgetStore.groupID) }

    static func set(_ action: CaptureAction) {
        defaults?.set(action.rawValue, forKey: key)
        defaults?.set(Date(), forKey: key + "At")
        // 动作是在 App 里运行的：马上通知界面
        NotificationCenter.default.post(name: .pendingCapture, object: nil)
    }

    /// 取出并清掉（只认 1 分钟内的，免得很久以后打开 App 突然弹出相机）
    static func take() -> CaptureAction? {
        guard let d = defaults, let raw = d.string(forKey: key) else { return nil }
        let at = d.object(forKey: key + "At") as? Date ?? .distantPast
        d.removeObject(forKey: key)
        guard Date().timeIntervalSince(at) < 60 else { return nil }
        return CaptureAction(rawValue: raw)
    }
}

extension Notification.Name {
    static let pendingCapture = Notification.Name("pendingCapture")
    static let pendingTaskToggles = Notification.Name("pendingTaskToggles")
}

struct CapturePhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "拍照留痕"
    static let description = IntentDescription("打开值班提醒的相机，拍完存进工作留痕。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        PendingCapture.set(.photo)
        return .result()
    }
}

struct CaptureRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "录音留痕"
    static let description = IntentDescription("打开值班提醒马上开始录音，停下就存进工作留痕。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        PendingCapture.set(.record)
        return .result()
    }
}

struct CaptureNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "记一笔留痕"
    static let description = IntentDescription("打开值班提醒写一笔文字记录。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        PendingCapture.set(.note)
        return .result()
    }
}

struct CapturePlanIntent: AppIntent {
    static let title: LocalizedStringResource = "拍数传计划"
    static let description = IntentDescription("打开值班提醒直接拍计划，按运营商分好以后发到各家微信群。可以设成轻点两下手机背面（辅助功能 › 触控 › 轻点背面）或者操作按钮。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        PendingCapture.set(.plan)
        return .result()
    }
}

struct QuickSyncControlIntent: AppIntent {
    static let title: LocalizedStringResource = "立即同步排班"
    static let description = IntentDescription("打开值班提醒立即拉取最新排班与各组工作内容。")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        PendingCapture.set(.sync)
        return .result()
    }
}

// MARK: - 小组件与锁屏实时活动勾选今天的任务（NSFileCoordinator 跨进程安全）

/// 小组件/锁屏上勾的任务先记在 App Group 里（小组件马上显示勾上），App 打开时原子取出并合并进任务清单。
enum PendingTaskToggles {
    struct Item: Codable, Hashable {
        var day: String
        var group: String
        var key: String
        var done: Bool
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetStore.groupID)?
            .appendingPathComponent("task-toggles.json")
    }

    static func load() -> [Item] {
        guard let url else { return [] }
        var result: [Item] = []
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { target in
            guard let data = try? Data(contentsOf: target) else { return }
            result = (try? JSONDecoder().decode([Item].self, from: data)) ?? []
        }
        return result
    }

    /// 原子读出并清空队列（防止扩展与主 App 并发写入丢失勾选）
    static func takeAll() -> [Item] {
        guard let url else { return [] }
        var result: [Item] = []
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { target in
            if let data = try? Data(contentsOf: target),
               let items = try? JSONDecoder().decode([Item].self, from: data) {
                result = items
            }
            try? FileManager.default.removeItem(at: target)
        }
        return result
    }

    static func append(_ item: Item) {
        guard let url else { return }
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { target in
            let current: [Item] = (try? Data(contentsOf: target))
                .flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
            var list = current.filter { !($0.day == item.day && $0.group == item.group && $0.key == item.key) }
            list.append(item)
            if let data = try? JSONEncoder().encode(list) {
                try? data.write(to: target, options: .atomic)
            }
        }
    }

    static func clear() {
        guard let url else { return }
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { target in
            try? FileManager.default.removeItem(at: target)
        }
    }
}

@available(iOS 17.0, *)
struct ToggleWidgetTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "勾选今天的任务"
    static let isDiscoverable = false

    @Parameter(title: "日期") var day: String
    @Parameter(title: "组") var group: String
    @Parameter(title: "事项") var key: String

    init() {}

    init(day: String, group: String, key: String) {
        self.day = day
        self.group = group
        self.key = key
    }

    func perform() async throws -> some IntentResult {
        guard !WidgetStore.isExternalRestricted,
              var snapshot = WidgetStore.load(), var tasks = snapshot.tasks,
              let i = tasks.firstIndex(where: { $0.day == day && $0.group == group && $0.key == key }) else { return .result() }
        tasks[i].done.toggle()
        snapshot.tasks = tasks
        PendingTaskToggles.append(.init(day: day, group: group, key: key, done: tasks[i].done))
        WidgetStore.save(snapshot)
        #if canImport(ActivityKit)
        let dayTasks = tasks.filter { $0.day == day }
        let doneCount = dayTasks.filter(\.done).count
        let nextUndone = dayTasks.first(where: { !$0.done })
        for activity in Activity<DutyAttributes>.activities where activity.attributes.day == day && activity.activityState == .active {
            var nextState = activity.content.state
            nextState.tasksDone = doneCount
            nextState.tasksTotal = dayTasks.count
            nextState.nextTask = nextUndone?.title
            nextState.nextTaskGroup = nextUndone?.group
            nextState.nextTaskKey = nextUndone?.key
            await activity.update(ActivityContent(state: nextState, staleDate: nextState.end))
        }
        #endif
        NotificationCenter.default.post(name: .pendingTaskToggles, object: nil)
        return .result()
    }
}
