import SwiftUI
import WidgetKit
import ActivityKit

struct ShiftEntry: TimelineEntry {
    let date: Date
    let today: WidgetDay?
    let tomorrow: WidgetDay?
    let hasData: Bool
    var lastSync: Date? = nil

    /// 超过一天没同步：小组件变灰并写上几天没同步，免得照着旧排班去上班
    var staleDays: Int? {
        guard let lastSync, date.timeIntervalSince(lastSync) > 24 * 3600 else { return nil }
        return max(1, Int(date.timeIntervalSince(lastSync) / 86400))
    }
}

struct ShiftProvider: TimelineProvider {
    private let sample = ShiftEntry(
        date: Date(),
        today: WidgetDay(date: "", title: "组D", emoji: "👥", colorHex: "#4A90E2"),
        tomorrow: WidgetDay(date: "", title: "组B", emoji: "👥", colorHex: "#4A90E2"),
        hasData: true)

    func placeholder(in context: Context) -> ShiftEntry { sample }

    func getSnapshot(in context: Context, completion: @escaping (ShiftEntry) -> Void) {
        completion(context.isPreview ? sample : entry(for: Date(), snapshot: WidgetStore.load()))
    }

    /// 准备今天和接下来 7 天每个 0 点的内容，以及「最后同步 + 24h」的精确过期节点，保证不打开 App 也能及时灰显提醒。
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShiftEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let start = calendar.startOfDay(for: now)
        var dates = [now]
        for offset in 1...7 {
            if let day = calendar.date(byAdding: .day, value: offset, to: start) {
                dates.append(day)
            }
        }
        if let lastSync = snapshot?.lastSync {
            let staleAt = lastSync.addingTimeInterval(24 * 3600 + 60)
            if staleAt > now, let end = dates.last, staleAt < end {
                dates.append(staleAt)
            }
        }
        let entries = dates.sorted().map { entry(for: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(for date: Date, snapshot: WidgetSnapshot?) -> ShiftEntry {
        let byDate = Dictionary((snapshot?.days ?? []).map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let tomorrow = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: date) ?? date
        return ShiftEntry(date: date,
                          today: byDate[WidgetStore.key(for: date)],
                          tomorrow: byDate[WidgetStore.key(for: tomorrow)],
                          hasData: snapshot != nil,
                          lastSync: snapshot?.lastSync)
    }
}

struct ShiftWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ShiftEntry

    // App 会把「取到了但没排班」的日子写成「未排班」；这里查不到的是还没取到数据的日子
    private var todayTitle: String { entry.today?.title ?? (entry.hasData ? "暂无数据" : "打开 App") }
    private var tomorrowTitle: String { entry.tomorrow?.title ?? "—" }
    private var color: Color { entry.staleDays != nil ? .gray : (entry.today.map { Color(hex: $0.colorHex).forWhiteText } ?? .gray) }
    private var staleText: String? { entry.staleDays.map { "⚠︎ \($0) 天没同步" } }

    private var weekday: String {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let c = Calendar(identifier: .gregorian).dateComponents([.month, .day, .weekday], from: entry.date)
        return "\(c.month ?? 0)/\(c.day ?? 0) 周\(names[(c.weekday ?? 1) - 1])"
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(WidgetStore.showsLockDetails ? "今天 · \(todayTitle)" : "查看今日排班").privacySensitive(WidgetStore.showsLockDetails)
                .widgetBackground(Color.clear)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Text(WidgetStore.showsLockDetails ? todayTitle : "排班").privacySensitive(WidgetStore.showsLockDetails)
                    .font(.system(size: 20, weight: .bold))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(4)
            }
            .widgetBackground(Color.clear)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(staleText ?? "今天 \(weekday)").font(.caption2)
                Text(WidgetStore.showsLockDetails ? todayTitle : "排班").privacySensitive(WidgetStore.showsLockDetails).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
                Text(WidgetStore.showsLockDetails ? "明天 · \(tomorrowTitle)" : "轻点查看今天和明天").privacySensitive(WidgetStore.showsLockDetails).font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetBackground(Color.clear)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    dayBlock(label: "今天 · \(weekday)", title: todayTitle, big: true)
                    Divider().overlay(Color.white.opacity(0.45))
                    dayBlock(label: "明天", title: tomorrowTitle, big: false)
                }
                syncFooter
            }
            .widgetPadding()
            .widgetBackground(color.gradient)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text(staleText ?? "今天 · \(weekday)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .opacity(0.9)
                Spacer(minLength: 0)
                Text(todayTitle)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.74)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text("明天：\(tomorrowTitle)")
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .opacity(0.9)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetPadding()
            .widgetBackground(color.gradient)
        }
    }

    /// 中号小组件底部：上次同步是多久以前
    @ViewBuilder private var syncFooter: some View {
        if let staleText {
            Text(staleText).font(.caption2.weight(.semibold)).foregroundStyle(.white)
        } else if let last = entry.lastSync {
            (Text("同步于 ") + Text(last, style: .relative) + Text("前"))
                .font(.caption2).foregroundColor(.white.opacity(0.82)).lineLimit(1)
        }
    }

    private func dayBlock(label: String, title: String, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).opacity(0.9).lineLimit(1)
            Spacer(minLength: 0)
            Text(title)
                .font(.system(big ? .title : .title2, design: .rounded, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.72)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// iOS 17 起系统自己留边距，再加一层会显得字小、挤；iOS 16 自己加
    @ViewBuilder
    func widgetPadding(_ length: CGFloat? = nil) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            self
        } else if let length {
            padding(length)
        } else {
            padding()
        }
    }

    /// iOS 17 起小组件要用 containerBackground 设置背景，iOS 16 用普通背景。
    @ViewBuilder
    func widgetBackground<S: ShapeStyle>(_ style: S) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(style, for: .widget)
        } else {
            background(style)
        }
    }
}

struct ShiftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: ShiftProvider()) { entry in
            ShiftWidgetView(entry: entry)
                .widgetURL(URL(string: "shiftreminder://day/\(WidgetStore.key(for: entry.date))"))
        }
        .configurationDisplayName("今日班组")
        .description("显示今天和明天的分工，每天 0 点自动更新。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

@main
struct ShiftWidgetBundle: WidgetBundle {
    var body: some Widget {
        ShiftWidget()
        WeekWidget()
        NextDutyWidget()
        PassCountdownWidget()
        TeamDutyWidget()
        WuMindQuickWidget()
        DutyLiveActivity()
        WuMindJobLiveActivity()
        CaptureWidget()
        if #available(iOSApplicationExtension 18.0, *) {
            RecordControl()
            PhotoControl()
            SyncControl()
        }
    }
}

/// 值遥测时锁屏和灵动岛上的倒计时 2.0：SF Symbol 徽章、进度条、灵动岛 isStale 态、iOS 17+ 锁屏一键勾清单
struct DutyLiveActivity: Widget {
    // ActivityKit may retain the shift after an individual pass has ended.
    // Require the same live batch without expiring the whole shift countdown.
    private func showsPass(_ state: DutyAttributes.ContentState) -> Bool {
        let now = Date()
        guard !WidgetStore.isExternalRestricted, let id = state.passReference,
              let end = state.nextPassEnd, end > now,
              let shared = WidgetStore.load(), shared.passReference == id,
              shared.hasValidPassBatch(at: now) else { return false }
        return shared.passWindows?.contains { $0.start == state.nextPassStart && $0.end == end } == true
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DutyAttributes.self) { context in
            let range = context.state.start...max(context.state.start, context.state.end)
            let accent = Color(hex: "#17A2B8")
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(accent.opacity(0.24))
                            .frame(width: 36, height: 36)
                        Image(systemName: context.isStale ? "checkmark.seal.fill" : "antenna.radiowaves.left.and.right")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(!WidgetStore.showsLockDetails ? (context.isStale ? "已下班" : "值班中") : context.isStale ? "\(context.attributes.post) · 已下班" : "\(context.attributes.post)值班中")
                            .font(.headline)
                        Text(WidgetStore.showsLockDetails ? context.state.after : "轻点查看交接与任务").privacySensitive(WidgetStore.showsLockDetails)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        if context.isStale {
                            Text("已交班").font(.subheadline.weight(.bold)).foregroundStyle(accent)
                        } else {
                            Text("离下班").font(.caption2).foregroundStyle(.secondary)
                            Text(timerInterval: range, countsDown: true)
                                .font(.title3.monospacedDigit().bold())
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 104, alignment: .trailing)
                        }
                    }
                }
                if !context.isStale {
                    ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(accent)
                }
                if !context.isStale, let sat = context.state.nextPassSatellite, showsPass(context.state) {
                    HStack(spacing: 6) {
                        if let link = URL(string: "shiftreminder://duty-plan"), !WidgetStore.isExternalRestricted {
                            Link(destination: link) {
                                Image(systemName: "calendar.badge.clock")
                                    .foregroundStyle(accent).frame(width: 32, height: 32)
                            }.accessibilityLabel("打开值班推演")
                        }
                        Text(WidgetStore.showsLockDetails ? "\(sat) · \(context.state.nextPassStation ?? "")" : "下次过境").privacySensitive(WidgetStore.showsLockDetails)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let start = context.state.nextPassStart {
                            let now = Date()
                            if start > now {
                                Text(timerInterval: now...start, countsDown: true)
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(accent)
                            } else {
                                Text("计划时段")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(accent)
                            }
                        }
                        if let total = context.state.upcomingPassCount, total > 1 {
                            Text("余\(total)圈")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                if WidgetStore.showsLockDetails, let tasks = context.state.tasksLine {
                    HStack(spacing: 8) {
                        Text(tasks).privacySensitive()
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if #available(iOSApplicationExtension 17.0, *),
                           !context.isStale,
                           let group = context.state.nextTaskGroup,
                           let key = context.state.nextTaskKey {
                            Button(intent: ToggleWidgetTaskIntent(day: context.attributes.day, group: group, key: key)) {
                                Label("完成此项", systemImage: "checkmark.circle.fill")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(accent.opacity(0.22), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding()
            .activityBackgroundTint(accent.opacity(0.22))
            .widgetURL(URL(string: "shiftreminder://checklist/\(context.attributes.day)"))
        } dynamicIsland: { context in
            let range = context.state.start...max(context.state.start, context.state.end)
            let accent = Color(hex: "#17A2B8")
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(WidgetStore.showsLockDetails ? context.attributes.post : "值班", systemImage: context.isStale ? "checkmark.seal.fill" : "antenna.radiowaves.left.and.right")
                        .font(.headline)
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.isStale {
                        Text("已下班")
                            .font(.headline)
                            .foregroundStyle(accent)
                    } else {
                        Text(timerInterval: range, countsDown: true)
                            .font(.headline.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        if !context.isStale {
                            ProgressView(timerInterval: range, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                                .tint(accent)
                        }
                        if !context.isStale, let sat = context.state.nextPassSatellite, showsPass(context.state) {
                            HStack(spacing: 5) {
                                Image(systemName: "paperplane.fill").font(.caption2).foregroundStyle(accent)
                                Text(WidgetStore.showsLockDetails ? "\(sat) · \(context.state.nextPassStation ?? "")" : "下次过境").privacySensitive(WidgetStore.showsLockDetails)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let start = context.state.nextPassStart {
                                    let now = Date()
                                    if start > now {
                                        Text(timerInterval: now...start, countsDown: true)
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(accent)
                                    } else {
                                        Text("计划时段").font(.caption2.weight(.bold)).foregroundStyle(accent)
                                    }
                                }
                            }
                        }
                        Text(WidgetStore.showsLockDetails ? context.state.after : "轻点查看交接与任务").privacySensitive(WidgetStore.showsLockDetails).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if WidgetStore.showsLockDetails, let tasks = context.state.tasksLine {
                            HStack(spacing: 6) {
                                Text(tasks).privacySensitive().font(.caption).lineLimit(1)
                                Spacer(minLength: 4)
                                if #available(iOSApplicationExtension 17.0, *),
                                   !context.isStale,
                                   let group = context.state.nextTaskGroup,
                                   let key = context.state.nextTaskKey {
                                    Button(intent: ToggleWidgetTaskIntent(day: context.attributes.day, group: group, key: key)) {
                                        Label("勾选", systemImage: "checkmark.circle.fill")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(accent.opacity(0.25), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "checkmark.seal.fill" : "antenna.radiowaves.left.and.right")
                    .foregroundStyle(accent)
            } compactTrailing: {
                if context.isStale {
                    Text("下班").font(.caption2.weight(.semibold)).foregroundStyle(accent)
                } else {
                    Text(timerInterval: range, countsDown: true)
                        .monospacedDigit()
                        .frame(maxWidth: 56)
                }
            } minimal: {
                Image(systemName: context.isStale ? "checkmark.seal.fill" : "antenna.radiowaves.left.and.right")
                    .foregroundStyle(accent)
            }
            .widgetURL(URL(string: "shiftreminder://checklist/\(context.attributes.day)"))
        }
    }
}

/// WUMIND 创作任务（视频 / 生图 / PPT / 3D）锁屏与灵动岛实时进度
struct WuMindJobLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WuMindJobActivityAttributes.self) { context in
            let isDone = context.state.phaseRaw == "completed"
            let isFailed = context.state.phaseRaw == "failed"
            let isActive = !isDone && !isFailed
            let accent = isDone
                ? Color(hex: "#10B981")
                : (isFailed ? Color(hex: "#EF4444") : Color(hex: "#6366F1"))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(accent.opacity(0.22))
                            .frame(width: 36, height: 36)
                        Image(systemName: isDone ? "checkmark.circle.fill" : (isFailed ? "exclamationmark.triangle.fill" : context.attributes.iconName))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("WUMIND · \(context.attributes.workTypeTitle)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if isActive {
                                Text(context.state.startedAt, style: .timer)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(WidgetStore.showsLockDetails ? context.attributes.title : (isDone ? "任务已完成" : (isFailed ? "任务未完成" : "正在生成"))).privacySensitive(WidgetStore.showsLockDetails)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if isDone {
                        Text("100%")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(accent)
                    } else if !isFailed {
                        Text("\(context.state.progress)%")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(accent)
                    }
                }
                if !isFailed {
                    ProgressView(value: Double(max(0, min(100, context.state.progress))), total: 100)
                        .tint(accent)
                }
                Text(WidgetStore.showsLockDetails ? context.state.statusText : "轻点查看任务").privacySensitive(WidgetStore.showsLockDetails)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding()
            .activityBackgroundTint(accent.opacity(0.16))
            .widgetURL(context.attributes.deepLinkURL)
        } dynamicIsland: { context in
            let isDone = context.state.phaseRaw == "completed"
            let isFailed = context.state.phaseRaw == "failed"
            let accent = isDone
                ? Color(hex: "#10B981")
                : (isFailed ? Color(hex: "#EF4444") : Color(hex: "#6366F1"))

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.workTypeTitle, systemImage: context.attributes.iconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if isDone {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accent)
                    } else if isFailed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(accent)
                    } else {
                        Text("\(context.state.progress)%")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(accent)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(WidgetStore.showsLockDetails ? context.attributes.title : (isDone ? "任务已完成" : (isFailed ? "任务未完成" : "正在生成"))).privacySensitive(WidgetStore.showsLockDetails)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        if !isFailed {
                            ProgressView(value: Double(max(0, min(100, context.state.progress))), total: 100)
                                .tint(accent)
                        }
                        Text(WidgetStore.showsLockDetails ? context.state.statusText : "轻点查看任务").privacySensitive(WidgetStore.showsLockDetails)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: isDone ? "checkmark.circle.fill" : (isFailed ? "exclamationmark.triangle.fill" : context.attributes.iconName))
                    .foregroundStyle(accent)
            } compactTrailing: {
                if isDone {
                    Text("完成")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                } else if isFailed {
                    Text("失败")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                } else {
                    Text("\(context.state.progress)%")
                        .font(.caption2.monospacedDigit().bold())
                        .foregroundStyle(accent)
                }
            } minimal: {
                Image(systemName: isDone ? "checkmark.circle.fill" : context.attributes.iconName)
                    .foregroundStyle(accent)
            }
            .widgetURL(context.attributes.deepLinkURL)
        }
    }
}

// MARK: - 本周 7 天

struct WeekEntry: TimelineEntry {
    let date: Date
    let days: [(key: String, label: String, dayNumber: Int, isToday: Bool, day: WidgetDay?)]
}

struct WeekProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeekEntry { entry(for: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (WeekEntry) -> Void) {
        completion(entry(for: Date(), snapshot: WidgetStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: Date())
        let entries = [entry(for: Date(), snapshot: snapshot)] + (1...7).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start).map { entry(for: $0, snapshot: snapshot) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    /// 从今天起 7 天
    func entry(for date: Date, snapshot: WidgetSnapshot?) -> WeekEntry {
        let calendar = Calendar(identifier: .gregorian)
        let byDate = Dictionary((snapshot?.days ?? []).map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let days = (0..<7).compactMap { offset -> (key: String, label: String, dayNumber: Int, isToday: Bool, day: WidgetDay?)? in
            guard let d = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
            let key = WidgetStore.key(for: d)
            let label = offset == 0 ? "今" : names[calendar.component(.weekday, from: d) - 1]
            let num = calendar.component(.day, from: d)
            return (key, label, num, offset == 0, byDate[key])
        }
        return WeekEntry(date: date, days: days)
    }
}

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WeekWidget", provider: WeekProvider()) { entry in
            HStack(spacing: 4) {
                ForEach(entry.days, id: \.key) { d in
                    Link(destination: URL(string: "shiftreminder://day/\(d.key)")!) {
                        VStack(spacing: 3) {
                            Text(d.label)
                                .font(.caption2.bold())
                                .foregroundStyle(d.isToday ? Color.accentColor : .secondary)
                            Text("\(d.dayNumber)")
                                .font(.system(size: 10, weight: d.isToday ? .bold : .medium, design: .rounded))
                                .foregroundStyle(d.isToday ? Color.accentColor : .secondary)
                            Text(d.day?.emoji ?? "").font(.caption2)
                            Text(d.day?.title ?? "—")
                                .font(.caption2.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .minimumScaleFactor(0.5)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 6)
                        .background((d.day.map { Color(hex: $0.colorHex) } ?? .gray).opacity(d.isToday ? 0.30 : 0.18),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(d.isToday ? Color.accentColor.opacity(0.65) : .clear, lineWidth: 1.2)
                        )
                    }
                    .accessibilityElement(children: .ignore)
                    .privacySensitive()
                    .accessibilityLabel(Text("\(d.dayNumber)日 \(d.label)，\(d.day?.title ?? "暂无排班数据")"))
                }
            }
            .widgetPadding(10)
            .widgetBackground(Color(.systemBackground))
        }
        .configurationDisplayName("本周排班")
        .description("从今天起 7 天的分工，点击任意一天直达详情。")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: - 下次遥测

struct NextDutyEntry: TimelineEntry {
    let date: Date
    /// 下一次遥测那天（yyyy-MM-dd）和离今天几天；nil 表示一个月内没有
    let next: (key: String, days: Int)?
    /// 网站还没排，是按顺序推算的
    var predicted = false
    /// 前面还有几个人（分线感知）
    var ahead: Int? = nil
    /// 所在轮转线
    var line: String? = nil
    /// 待休天数
    var rest: Int? = nil
}

struct NextDutyProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextDutyEntry { NextDutyEntry(date: Date(), next: ("", 3), ahead: 2) }

    func getSnapshot(in context: Context, completion: @escaping (NextDutyEntry) -> Void) {
        completion(entry(for: Date(), snapshot: WidgetStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextDutyEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: Date())
        let entries = [entry(for: Date(), snapshot: snapshot)] + (1...7).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start).map { entry(for: $0, snapshot: snapshot) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    func entry(for date: Date, snapshot: WidgetSnapshot?) -> NextDutyEntry {
        let calendar = WidgetDateMath.calendar
        let today = WidgetStore.key(for: date)
        let snapshotDay = snapshot.map { WidgetStore.key(for: $0.updated) }
        let isSnapshotDay = snapshotDay == today
        // App 算好的下次遥测（网站排好的或按顺序推算的），和今天页一致
        if let key = snapshot?.nextDuty, key >= today, let nextDate = WidgetDateMath.date(from: key) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: nextDate)).day ?? 0
            // 前面还有几人是生成快照当天的排队位置：跨零点或已是值班当天后不再沿用旧数字
            let ahead = (isSnapshotDay && days > 0) ? snapshot?.nextDutyAhead : nil
            return NextDutyEntry(date: date, next: (key, days), predicted: snapshot?.nextDutyPredicted == true,
                                 ahead: ahead, line: snapshot?.nextDutyLine,
                                 rest: snapshot?.restBalance)
        }
        // 兜底匹配：严格排除「值班调休」「值班休息」「值班请假」「值班交接前」
        let next = (snapshot?.days ?? []).filter { day in
            guard day.date >= today else { return false }
            let t = day.title
            if t.contains("遥测") { return true }
            return t.contains("值班") && !t.contains("交班") && !t.contains("交接")
                && !t.contains("调休") && !t.contains("休息") && !t.contains("请假")
        }.map(\.date).min()
        guard let next, let nextDate = WidgetDateMath.date(from: next) else {
            return NextDutyEntry(date: date, next: nil, ahead: nil, line: snapshot?.nextDutyLine, rest: snapshot?.restBalance)
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: nextDate)).day ?? 0
        let ahead = (isSnapshotDay && days > 0) ? snapshot?.nextDutyAhead : nil
        return NextDutyEntry(date: date, next: (next, days), ahead: ahead, line: snapshot?.nextDutyLine, rest: snapshot?.restBalance)
    }
}

enum WidgetDateMath {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }

    static func date(from yyyyMMdd: String) -> Date? {
        let parts = yyyyMMdd.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: m, day: d))
    }
}

struct NextDutyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextDutyWidget", provider: NextDutyProvider()) { entry in
            NextDutyView(entry: entry)
                .widgetURL(URL(string: "shiftreminder://forecast"))
        }
        .configurationDisplayName("下次遥测")
        .description("距离下一次遥测还有几天、前面排了几人。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct NextDutyView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NextDutyEntry

    private var big: String {
        guard let n = entry.next else { return "—" }
        return n.days == 0 ? "今天" : "\(n.days)"
    }
    private var dateText: String {
        guard let key = entry.next?.key, key.count == 10 else { return "一个月内没有" }
        return (entry.predicted ? "约 " : "") + "\(Int(key.dropFirst(5).prefix(2)) ?? 0)月\(Int(key.suffix(2)) ?? 0)日"
            + (entry.predicted ? "（推算）" : "")
    }
    private var queueBadge: String? {
        guard let ahead = entry.ahead else { return nil }
        let prefix = entry.line.map { "\($0) · " } ?? ""
        return ahead == 0 ? "\(prefix)下一个轮到你" : "\(prefix)前面 \(ahead) 人"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "antenna.radiowaves.left.and.right").font(.caption2)
                    Text(WidgetStore.showsLockDetails ? big : "遥测").privacySensitive().font(.system(size: 18, weight: .bold)).minimumScaleFactor(0.5)
                }
            }
            .widgetBackground(Color.clear)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("📡 下次遥测").font(.caption2)
                Text(WidgetStore.showsLockDetails ? (entry.next.map { $0.days == 0 ? "今天" : "\($0.days) 天后" } ?? "—") : "值班日历").privacySensitive().font(.headline)
                Text(WidgetStore.showsLockDetails ? (queueBadge ?? dateText) : "轻点查看安排").privacySensitive(WidgetStore.showsLockDetails).font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetBackground(Color.clear)
        default:
            VStack(alignment: .leading, spacing: 3) {
                Text("📡 下次遥测").font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(big).font(.system(.largeTitle, design: .rounded, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                    if let n = entry.next, n.days > 0 { Text("天后").font(.caption) }
                }
                Spacer(minLength: 0)
                Text(dateText).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                if let q = queueBadge {
                    Text(q).font(.caption2.weight(.semibold)).opacity(0.9).lineLimit(1)
                } else if let rest = entry.rest, rest > 0 {
                    Text("待休 \(rest) 天").font(.caption2.weight(.semibold)).opacity(0.85)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetPadding()
            .widgetBackground(Color(hex: "#17A2B8").gradient)
        }
    }
}


// MARK: - 工作留痕 + 今天要做（可以直接勾）

struct CaptureEntry: TimelineEntry {
    let date: Date
    let tasks: [WidgetTask]
}

struct CaptureProvider: TimelineProvider {
    static let sample = [
        WidgetTask(day: "", group: "组A", key: "组A|巡检机房", title: "巡检机房", done: true),
        WidgetTask(day: "", group: "组A", key: "组A|填写日志", title: "填写日志", done: false),
        WidgetTask(day: "", group: "组A", key: "组A|交接班", title: "交接班", done: false),
    ]

    func placeholder(in context: Context) -> CaptureEntry { CaptureEntry(date: Date(), tasks: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (CaptureEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(for: Date(), snapshot: WidgetStore.load()))
    }

    /// 预埋今天和明天 0 点的条目：跨过零点即使 App 没打开也能自动切到明天的清单
    func getTimeline(in context: Context, completion: @escaping (Timeline<CaptureEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        let entries = [entry(for: now, snapshot: snapshot), entry(for: midnight, snapshot: snapshot)]
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(for date: Date, snapshot: WidgetSnapshot?) -> CaptureEntry {
        let dayKey = WidgetStore.key(for: date)
        return CaptureEntry(date: date, tasks: (snapshot?.tasks ?? []).filter { $0.day == dayKey })
    }
}

struct CaptureWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CaptureEntry

    var body: some View {
        let visibleLimit = family == .systemLarge ? 8 : 2
        let visibleTasks = Array(entry.tasks.prefix(visibleLimit))
        let overflowCount = max(0, entry.tasks.count - visibleTasks.count)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                captureButton(.photo, "camera.fill", "拍照")
                captureButton(.record, "mic.fill", "录音")
                captureButton(.note, "square.and.pencil", "记一笔")
                captureButton(.plan, "antenna.radiowaves.left.and.right", "数传")
            }
            if entry.tasks.isEmpty {
                Text("今天没有待办清单").font(.caption).foregroundStyle(.secondary)
            } else {
                let done = entry.tasks.filter(\.done).count
                HStack {
                    Text("今天要做").font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(done)/\(entry.tasks.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ForEach(visibleTasks, id: \.uniqueWidgetID) { task in
                    taskRow(task)
                }
                if overflowCount > 0 {
                    Text("还有 +\(overflowCount) 项 · 点开查看全部")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetPadding(family == .systemLarge ? 16 : 12)
        .widgetBackground(Color(.systemBackground))
    }

    private func captureButton(_ action: CaptureAction, _ icon: String, _ title: String) -> some View {
        Link(destination: action.url) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func taskRow(_ task: WidgetTask) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(task.done ? Color.green : Color.secondary)
            Text(task.title).privacySensitive()
                .font(.caption)
                .strikethrough(task.done)
                .foregroundStyle(task.done ? Color.secondary : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        if #available(iOSApplicationExtension 17.0, *) {
            Button(intent: ToggleWidgetTaskIntent(day: task.day, group: task.group, key: task.key)) { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }
}

private extension WidgetTask {
    var uniqueWidgetID: String { "\(day)|\(group)|\(key)" }
}

struct CaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CaptureWidget", provider: CaptureProvider()) { entry in
            CaptureWidgetView(entry: entry)
        }
        .configurationDisplayName("工作留痕与清单")
        .description("一点就拍照、录音、记一笔、拍数传；今天的任务直接在这里勾。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: - 控制中心 / 锁屏 / 操作按钮（iOS 18）

@available(iOSApplicationExtension 18.0, *)
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.kriswu.shiftreminder.record") {
            ControlWidgetButton(action: CaptureRecordIntent()) {
                Label("录音留痕", systemImage: "mic.fill")
            }
        }
        .displayName("录音留痕")
        .description("打开值班提醒马上开始录音。")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct PhotoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.kriswu.shiftreminder.photo") {
            ControlWidgetButton(action: CapturePhotoIntent()) {
                Label("拍照留痕", systemImage: "camera.fill")
            }
        }
        .displayName("拍照留痕")
        .description("打开值班提醒的相机，拍完存进工作留痕。")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct SyncControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.kriswu.shiftreminder.sync") {
            ControlWidgetButton(action: QuickSyncControlIntent()) {
                Label("立即同步排班", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("立即同步排班")
        .description("一键打开值班提醒并拉取最新排班与各组工作内容。")
    }
}

extension Color {
    /// 用户选的浅色（黄、浅绿）上白字看不清：太亮的压暗一些
    var forWhiteText: Color {
        let ui = UIColor(self)
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getHue(&h, saturation: &sat, brightness: &b, alpha: &a) else { return self }
        // 亮度高、饱和度不高的颜色白字最难看清
        let luminance = b * (1 - sat * 0.5)
        guard luminance > 0.62 else { return self }
        return Color(hue: Double(h), saturation: Double(min(1, sat + 0.1)), brightness: Double(b * 0.62 / luminance), opacity: Double(a))
    }
}

// MARK: - 谁值遥测

struct TeamDutyEntry: TimelineEntry {
    let date: Date
    let today: String?
    let tomorrow: String?
    let hasData: Bool
}

struct TeamDutyProvider: TimelineProvider {
    func placeholder(in context: Context) -> TeamDutyEntry {
        TeamDutyEntry(date: Date(), today: "张三", tomorrow: "李四", hasData: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (TeamDutyEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(for: Date(), snapshot: WidgetStore.load()))
    }

    /// 今天和接下来 7 天每个 0 点换一次
    func getTimeline(in context: Context, completion: @escaping (Timeline<TeamDutyEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: Date())
        let entries = [entry(for: Date(), snapshot: snapshot)] + (1...7).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start).map { entry(for: $0, snapshot: snapshot) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    func entry(for date: Date, snapshot: WidgetSnapshot?) -> TeamDutyEntry {
        let tomorrow = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: date) ?? date
        let duty = snapshot?.teamDuty ?? [:]
        return TeamDutyEntry(date: date, today: duty[WidgetStore.key(for: date)], tomorrow: duty[WidgetStore.key(for: tomorrow)],
                             hasData: snapshot?.teamDuty != nil)
    }
}

struct TeamDutyView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TeamDutyEntry

    private var todayText: String { entry.today ?? (entry.hasData ? "还没排" : "打开 App") }
    private var tomorrowText: String { entry.tomorrow ?? "还没排" }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(WidgetStore.showsLockDetails ? "今天 · \(todayText)" : "查看团队排班").privacySensitive(WidgetStore.showsLockDetails)
                .widgetBackground(Color.clear)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("遥测值班", systemImage: "antenna.radiowaves.left.and.right").font(.caption2)
                Text(WidgetStore.showsLockDetails ? "今天 \(todayText)" : "团队排班").privacySensitive(WidgetStore.showsLockDetails).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                Text(WidgetStore.showsLockDetails ? "明天 \(tomorrowText)" : "轻点查看今天和明天").privacySensitive(WidgetStore.showsLockDetails).font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetBackground(Color.clear)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text("📡 谁值遥测").font(.caption.weight(.semibold)).opacity(0.9)
                Spacer(minLength: 0)
                Text("今天").font(.caption2).opacity(0.85)
                Text(todayText).font(.system(.title2, design: .rounded, weight: .bold))
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text("明天 \(tomorrowText)").font(.caption).lineLimit(1).minimumScaleFactor(0.6).opacity(0.9)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetPadding()
            .widgetBackground(Color(hex: "#17A2B8").forWhiteText.gradient)
        }
    }
}

struct TeamDutyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TeamDutyWidget", provider: TeamDutyProvider()) { entry in
            TeamDutyView(entry: entry)
                .widgetURL(URL(string: "shiftreminder://day/\(WidgetStore.key(for: entry.date))"))
        }
        .configurationDisplayName("谁值遥测")
        .description("今天、明天值遥测的同事。")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - WUMIND 快捷工作台小组件（独立于值班数据，内外账号均可用）

struct WuMindQuickWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WuMindQuickWidgetSnapshot
}

struct WuMindQuickWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> WuMindQuickWidgetEntry {
        WuMindQuickWidgetEntry(
            date: Date(),
            snapshot: WuMindQuickWidgetSnapshot(
                activeJobCount: 1,
                latestWorkTitle: "季度经营复盘 PPT",
                latestWorkTypeTitle: "PPT",
                latestWorkID: nil,
                conversationCount: 6,
                updatedAt: Date()
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WuMindQuickWidgetEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let snap = WuMindQuickWidgetStore.load() ?? WuMindQuickWidgetSnapshot()
        completion(WuMindQuickWidgetEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WuMindQuickWidgetEntry>) -> Void) {
        let snap = WuMindQuickWidgetStore.load() ?? WuMindQuickWidgetSnapshot()
        let entry = WuMindQuickWidgetEntry(date: Date(), snapshot: snap)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

struct WuMindQuickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WuMindQuickWidgetEntry

    private var snap: WuMindQuickWidgetSnapshot { entry.snapshot }

    private var obsidianGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.08, green: 0.10, blue: 0.16),
                Color(red: 0.14, green: 0.16, blue: 0.28),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                Circle().fill(.thinMaterial)
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
            }
            .widgetURL(URL(string: "shiftreminder://wumind/new"))
            .widgetBackground(Color.clear)

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles").font(.caption2)
                    Text("WuMind").font(.caption2.weight(.semibold))
                }
                if snap.activeJobCount > 0 {
                    Text("\(snap.activeJobCount) 项任务生成中")
                        .font(.headline)
                        .lineLimit(1)
                } else if WidgetStore.showsLockDetails, let title = snap.latestWorkTitle, !title.isEmpty {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                } else {
                    Text("点此快速提问")
                        .font(.headline)
                }
                Text(WidgetStore.showsLockDetails && snap.conversationCount > 0 ? "历史对话 \(snap.conversationCount) 段" : "新对话 · 语音 · 创作")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(URL(string: "shiftreminder://wumind/new"))
            .widgetBackground(Color.clear)

        case .systemSmall:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.66, green: 0.74, blue: 1.0))
                    Text("WuMind")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                Spacer(minLength: 0)
                if snap.activeJobCount > 0 {
                    Text("\(snap.activeJobCount) 项进行中")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("点击查看任务进度")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.72))
                } else if let title = snap.latestWorkTitle, !title.isEmpty {
                    Text(snap.latestWorkTypeTitle ?? "最近作品")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(red: 0.72, green: 0.80, blue: 1.0))
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                } else {
                    Text("快速提问")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("对话 · 生图 · PPT")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetPadding()
            .widgetURL(URL(string: snap.latestWorkID.map { "shiftreminder://wumind/work/\($0)" } ?? "shiftreminder://wumind/new"))
            .widgetBackground(obsidianGradient)

        default:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.66, green: 0.74, blue: 1.0))
                    Text("WuMind 快捷入口")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    if snap.activeJobCount > 0 {
                        Text("\(snap.activeJobCount) 生成中")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.indigo.opacity(0.7), in: Capsule())
                    } else if let latest = snap.latestWorkTitle, !latest.isEmpty {
                        Text(latest)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 8) {
                    quickLink(title: "新对话", icon: "bubble.left.and.bubble.right.fill", url: "shiftreminder://wumind/new")
                    quickLink(title: "语音通话", icon: "waveform", url: "shiftreminder://wumind/voice")
                    quickLink(title: "创意生图", icon: "photo.on.rectangle.angled", url: "shiftreminder://wumind/studio/image")
                    quickLink(title: "我的作品", icon: "square.stack.3d.up.fill", url: "shiftreminder://wumind/works")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetPadding()
            .widgetBackground(obsidianGradient)
        }
    }

    private func quickLink(title: String, icon: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
            )
        }
    }
}

struct WuMindQuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WuMindQuickWidgetStore.kind, provider: WuMindQuickWidgetProvider()) { entry in
            WuMindQuickWidgetView(entry: entry)
        }
        .configurationDisplayName("WuMind 快捷入口")
        .description("一键新建对话、实时语音、生图或查看最近作品与生成进度。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}
