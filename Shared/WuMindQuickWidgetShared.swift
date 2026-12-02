import Foundation
import WidgetKit

/// Lightweight snapshot shared between the main App and the independent `WuMindQuickWidget` extension.
/// Strictly contains ONLY WUMIND data (active jobs, latest work, conversation count) — NEVER internal Duty data —
/// so both internal staff and external / guest accounts can safely use the WUMIND Home/Lock Screen widget.
struct WuMindQuickWidgetSnapshot: Codable, Equatable, Sendable {
    var activeJobCount: Int
    var latestWorkTitle: String?
    var latestWorkTypeTitle: String?
    var latestWorkID: String?
    var conversationCount: Int
    var updatedAt: Date

    init(
        activeJobCount: Int = 0,
        latestWorkTitle: String? = nil,
        latestWorkTypeTitle: String? = nil,
        latestWorkID: String? = nil,
        conversationCount: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.activeJobCount = activeJobCount
        self.latestWorkTitle = latestWorkTitle
        self.latestWorkTypeTitle = latestWorkTypeTitle
        self.latestWorkID = latestWorkID
        self.conversationCount = conversationCount
        self.updatedAt = updatedAt
    }
}

enum WuMindQuickWidgetStore {
    static let kind = "WuMindQuickWidget"

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetStore.groupID)?
            .appendingPathComponent("wumind_quick_widget.json")
    }

    static func save(_ snapshot: WuMindQuickWidgetSnapshot) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }

    static func updateConversationCount(_ count: Int) {
        var snap = load() ?? WuMindQuickWidgetSnapshot()
        guard snap.conversationCount != count else { return }
        snap.conversationCount = count
        snap.updatedAt = Date()
        save(snap)
    }

    static func load() -> WuMindQuickWidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WuMindQuickWidgetSnapshot.self, from: data)
    }

    static func clear() {
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
