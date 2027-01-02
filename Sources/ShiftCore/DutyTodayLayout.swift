/// 今天页日期、今天的班、提醒横幅下面那些卡片
enum TodayCard: String, CaseIterable, Identifiable {
    case week, workLog, dutyInsight, tasks, changes, meeting, stats, favorites, upcoming, syncStatus

    // Older layouts stored "games" in both card order and hidden cards.
    // Retain its visibility preference now that the shortcut sits by the date.
    static let gamesShortcutKey = "games"

    var id: String { rawValue }
}

/// Derive presentation from the existing preference keys. A temporary expansion
/// or an active warning must never write back to the user's custom ordering.
struct DutyTodayLayout {
    let leading: [TodayCard]
    let remaining: [TodayCard]
    let canExpand: Bool
    let showDepartmentShortcut: Bool
    let showNextMetric: Bool
    let warningsOnly: Bool

    /// Only fresh profiles opt in implicitly. Empty legacy orders still mean
    /// department first, including backups that predate configurable home cards.
    static let recommendedOrder = ([TodayCard.week, .meeting, .stats] +
        TodayCard.allCases.filter { ![.week, .meeting, .stats].contains($0) }).map(\.rawValue)

    static func order(stored: [String]) -> [TodayCard] {
        let defaults = TodayCard.allCases
        if stored.isEmpty {
            return [.meeting, .stats] + defaults.filter { $0 != .meeting && $0 != .stats }
        }
        return CardOrder.resolve(stored: stored, defaults: defaults.map(\.rawValue)).compactMap(TodayCard.init)
    }

    init(stored: [String], hidden: [String], expanded: Bool, restWarning: Bool, hasTurn: Bool) {
        let excluded = Set(hidden)
        let cards = Self.order(stored: stored).filter { !excluded.contains($0.rawValue) }
        let primary = Array(cards.prefix(2))
        let showWarning = restWarning && cards.contains(.dutyInsight) && !primary.contains(.dutyInsight)
        // Keep the expand/collapse control anchored immediately below the primary cards.
        canExpand = cards.count > primary.count + (showWarning ? 1 : 0)
        let expand = canExpand && expanded
        leading = !expand && showWarning ? primary + [.dutyInsight] : primary
        remaining = expand ? Array(cards.dropFirst(2)) : []
        let visible = leading + remaining
        warningsOnly = !expand && showWarning && visible.contains(.stats)
        showDepartmentShortcut = !visible.contains(.meeting)
        showNextMetric = warningsOnly || !visible.contains(.dutyInsight) || !hasTurn
    }
}
