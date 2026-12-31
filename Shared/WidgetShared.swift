import SwiftUI
import WidgetKit

/// App 和小组件共用的数据：App 每次同步/修改排班后写入，小组件读取后显示今天、明天的分工。
struct WidgetDay: Codable, Hashable {
    var date: String        // yyyy-MM-dd
    var title: String       // 组D、组A+组E、无分工…
    var emoji: String
    var colorHex: String
}

/// 今天组别要做的一件事（小组件上可以直接勾）
struct WidgetTask: Codable, Hashable {
    var day: String
    var group: String
    /// 和 App 里任务清单的 key 一样（「0.巡检机房」）
    var key: String
    var title: String
    var done: Bool
}

struct WidgetPassWindow: Codable {
    let start: Date
    let end: Date?
}

struct WidgetSnapshot: Codable {
    var days: [WidgetDay]
    var updated: Date
    /// 今天的任务清单（旧版本写的没有这一项）
    var tasks: [WidgetTask]? = nil
    /// 下次遥测（yyyy-MM-dd），和 App 今天页同一个结果；是不是推算的（网站还没排）
    var nextDuty: String? = nil
    var nextDutyPredicted: Bool? = nil
    /// 前面还有几个人（分线感知）
    var nextDutyAhead: Int? = nil
    /// 所在轮转线（如「研发」「生产」）
    var nextDutyLine: String? = nil
    /// 最后一次同步成功的时间
    var lastSync: Date? = nil
    /// 我还有几天待休
    var restBalance: Int? = nil
    /// 每天谁值遥测（yyyy-MM-dd → 「张三、李四」），给「谁值遥测」小组件用
    var teamDuty: [String: String]? = nil
    var passWindows: [WidgetPassWindow]? = nil
    // Only a random batch identifier and absolute times cross into the app group.
    // A task toggle or unrelated roster refresh must never renew an old plan.
    var passReference: String? = nil
    var passExpiresAt: Date? = nil

    func hasValidPassBatch(at date: Date) -> Bool {
        guard let expiry = passExpiresAt, passReference != nil else { return false }
        return updated <= date && date < expiry && date >= expiry.addingTimeInterval(-86_400)
    }
}

enum WidgetStore {
    static let kind = "ShiftWidget"
    private static let defaultGroup = "group.com.kriswu.shiftreminder"

    /// App Group 名称。SideStore / AltStore 安装时会给 App Group 改名，并写在主 App 的 Info.plist 的 ALTAppGroups 里。
    static var groupID: String {
        for bundle in [Bundle.main, mainAppBundle].compactMap({ $0 }) {
            if let groups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String], let first = groups.first {
                return first
            }
        }
        return defaultGroup
    }

    /// 在小组件里找到主 App 的 bundle（ShiftReminder.app/PlugIns/ShiftWidget.appex）。
    private static var mainAppBundle: Bundle? {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "appex" else { return nil }
        return Bundle(url: url.deletingLastPathComponent().deletingLastPathComponent())
    }

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("widget.json")
    }

    // MARK: - External account boundary (shared by App, Widget and extensions)

    private static let externalRestrictedKey = "widget.externalAccountRestricted.v1"
    static let lockDetailsKey = "widget.showLockDetails.v1"
    static var showsLockDetails: Bool {
        !isExternalRestricted && groupDefaults?.bool(forKey: lockDetailsKey) == true
    }

    private static var groupDefaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    /// True while an external / guest account is active in the main App. Internal duty
    /// schedules, task lists and team rosters must never be rendered by widgets,
    /// Live Activities or extensions in that state.
    static var isExternalRestricted: Bool {
        groupDefaults?.bool(forKey: externalRestrictedKey) ?? false
    }

    /// Called by the main App whenever the account boundary changes. Entering the
    /// external boundary wipes the cached duty snapshot and pending widget toggles.
    static func setExternalRestricted(_ restricted: Bool) {
        let changed = isExternalRestricted != restricted
        groupDefaults?.set(restricted, forKey: externalRestrictedKey)
        if restricted {
            groupDefaults?.removeObject(forKey: lockDetailsKey)
            clearDutyData()
        }
        if changed || restricted {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Remove every internal duty artefact from the App Group container.
    static func clearDutyData() {
        if let url = fileURL {
            var coordError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { target in
                try? FileManager.default.removeItem(at: target)
            }
        }
        PendingTaskToggles.clear()
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard !isExternalRestricted else { return }
        guard let url = fileURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { target in
            try? data.write(to: target, options: .atomic)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func load() -> WidgetSnapshot? {
        guard !isExternalRestricted else { return nil }
        guard let url = fileURL else { return nil }
        var loaded: WidgetSnapshot?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { target in
            guard let data = try? Data(contentsOf: target) else { return }
            loaded = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        }
        return loaded
    }

    static func key(for date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x8E8E93
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}
