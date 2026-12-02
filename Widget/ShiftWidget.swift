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

    /// 准备今天和接下来 7 天每个 0 点的内容，过了 0 点自动换成新的一天，不需要打开 App。
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShiftEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: Date())
        var entries = [entry(for: Date(), snapshot: snapshot)]
        for offset in 1...7 {
            if let day = calendar.date(byAdding: .day, value: offset, to: start) {
                entries.append(entry(for: day, snapshot: snapshot))
            }
        }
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
            Text("今天：\(todayTitle)")
                .widgetBackground(Color.clear)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Text(todayTitle)
                    .font(.system(size: 20, weight: .bold))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(4)
            }
            .widgetBackground(Color.clear)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(staleText ?? "今天 \(weekday)").font(.caption2)
                Text(todayTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
                Text("明天：\(tomorrowTitle)").font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetBackground(Color.clear)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    dayBlock(label: "今天", title: todayTitle, big: true)
                    Divider().overlay(Color.white.opacity(0.5))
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
                .font(.caption2).foregroundColor(.white.opacity(0.8)).lineLimit(1)
        }
    }

    private func dayBlock(label: String, title: String, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).opacity(0.9)
            Spacer(minLength: 0)
            Text(title)
                .font(.system(big ? .largeTitle : .title, design: .rounded, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.74)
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
        TeamDutyWidget()
        WuMindQuickWidget()
        DutyLiveActivity()
        WuMindJobLiveActivity()
        CaptureWidget()
        if #available(iOSApplicationExtension 18.0, *) {
            RecordControl()
            PhotoControl()
        }
    }
}

/// 值遥测时锁屏和灵动岛上的倒计时
struct DutyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DutyAttributes.self) { context in
            HStack(spacing: 12) {
                Text("📡").font(.largeTitle)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(context.attributes.post)值班中").font(.headline)
                    Text(context.state.after).font(.caption).foregroundStyle(.secondary)
                    if let tasks = context.state.tasksLine {
                        Text(tasks).font(.caption).lineLimit(1)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if context.isStale {
                        Text("已下班").font(.title3.bold())
                    } else {
                        Text("离下班").font(.caption2).foregroundStyle(.secondary)
                        Text(timerInterval: context.state.start...max(context.state.start, context.state.end), countsDown: true)
                            .font(.title2.monospacedDigit().bold())
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 110, alignment: .trailing)
                    }
                }
            }
            .padding()
            .activityBackgroundTint(Color(hex: "#17A2B8").opacity(0.25))
            // 点一下打开值班那天（清单在那里勾）
            .widgetURL(URL(string: "shiftreminder://day/\(context.attributes.day)"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("📡 \(context.attributes.post)").font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: context.state.start...max(context.state.start, context.state.end), countsDown: true)
                        .font(.headline.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.after).font(.caption).foregroundStyle(.secondary)
                        if let tasks = context.state.tasksLine {
                            Text(tasks).font(.caption).lineLimit(1)
                        }
                    }
                }
            } compactLeading: {
                Text("📡")
            } compactTrailing: {
                Text(timerInterval: context.state.start...max(context.state.start, context.state.end), countsDown: true)
                    .monospacedDigit()
                    .frame(maxWidth: 56)
            } minimal: {
                Text("📡")
            }
            .widgetURL(URL(string: "shiftreminder://day/\(context.attributes.day)"))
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
                        Text(context.attributes.title)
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
                Text(context.state.statusText)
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
                        Text(context.attributes.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        if !isFailed {
                            ProgressView(value: Double(max(0, min(100, context.state.progress))), total: 100)
                                .tint(accent)
                        }
                        Text(context.state.statusText)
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
    let days: [(key: String, label: String, day: WidgetDay?)]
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
        let entries = [entry(for: Date(), snapshot: snapshot)] + (1...3).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start).map { entry(for: $0, snapshot: snapshot) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    /// 从今天起 7 天
    func entry(for date: Date, snapshot: WidgetSnapshot?) -> WeekEntry {
        let calendar = Calendar(identifier: .gregorian)
        let byDate = Dictionary((snapshot?.days ?? []).map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let days = (0..<7).compactMap { offset -> (key: String, label: String, day: WidgetDay?)? in
            guard let d = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
            let key = WidgetStore.key(for: d)
            let label = offset == 0 ? "今" : names[calendar.component(.weekday, from: d) - 1]
            return (key, label, byDate[key])
        }
        return WeekEntry(date: date, days: days)
    }
}

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WeekWidget", provider: WeekProvider()) { entry in
            HStack(spacing: 4) {
                ForEach(entry.days, id: \.key) { d in
                    VStack(spacing: 4) {
                        Text(d.label).font(.caption2.bold()).foregroundStyle(.secondary)
                        Text(d.day?.emoji ?? "").font(.caption)
                        Text(d.day?.title ?? "—")
                            .font(.caption2.bold())
                            .lineLimit(2)
                            .minimumScaleFactor(0.5)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 6)
                    .background((d.day.map { Color(hex: $0.colorHex) } ?? .gray).opacity(0.22),
                                in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(d.label)，\(d.day?.title ?? "暂无排班数据")"))
                }
            }
            .widgetPadding(10)
            .widgetBackground(Color(.systemBackground))
        }
        .configurationDisplayName("本周排班")
        .description("从今天起 7 天的分工。")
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
    /// 待休天数
    var rest: Int? = nil
}

struct NextDutyProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextDutyEntry { NextDutyEntry(date: Date(), next: ("", 3)) }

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
        let calendar = Calendar(identifier: .gregorian)
        let today = WidgetStore.key(for: date)
        // App 算好的下次遥测（网站排好的或按顺序推算的），和今天页一致
        if let key = snapshot?.nextDuty, key >= today, let nextDate = DateFormatterCache.day.date(from: key) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: nextDate)).day ?? 0
            return NextDutyEntry(date: date, next: (key, days), predicted: snapshot?.nextDutyPredicted == true,
                                 rest: snapshot?.restBalance)
        }
        let next = (snapshot?.days ?? []).filter { $0.date >= today && ($0.title.contains("遥测") || ($0.title.contains("值班") && !$0.title.contains("交班") && !$0.title.contains("交接"))) }.map(\.date).min()
        guard let next, let nextDate = DateFormatterCache.day.date(from: next) else {
            return NextDutyEntry(date: date, next: nil, rest: snapshot?.restBalance)
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: nextDate)).day ?? 0
        return NextDutyEntry(date: date, next: (next, days), rest: snapshot?.restBalance)
    }
}

enum DateFormatterCache {
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

struct NextDutyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextDutyWidget", provider: NextDutyProvider()) { entry in
            NextDutyView(entry: entry)
        }
        .configurationDisplayName("下次遥测")
        .description("距离下一次遥测还有几天。")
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

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text("📡").font(.caption2)
                    Text(big).font(.system(size: 18, weight: .bold)).minimumScaleFactor(0.5)
                }
            }
            .widgetBackground(Color.clear)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("📡 下次遥测").font(.caption2)
                Text(entry.next.map { $0.days == 0 ? "今天" : "\($0.days) 天后" } ?? "—").font(.headline)
                Text(dateText).font(.caption2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetBackground(Color.clear)
        default:
            VStack(alignment: .leading, spacing: 4) {
                Text("📡 下次遥测").font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(big).font(.system(.largeTitle, design: .rounded, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                    if let n = entry.next, n.days > 0 { Text("天后").font(.caption) }
                }
                Spacer(minLength: 0)
                Text(dateText).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                if let rest = entry.rest, rest > 0 {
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
        WidgetTask(day: "", group: "组A", key: "0.巡检机房", title: "巡检机房", done: true),
        WidgetTask(day: "", group: "组A", key: "1.填写日志", title: "填写日志", done: false),
        WidgetTask(day: "", group: "组A", key: "2.交接班", title: "交接班", done: false),
    ]

    func placeholder(in context: Context) -> CaptureEntry { CaptureEntry(date: Date(), tasks: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (CaptureEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CaptureEntry>) -> Void) {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date().addingTimeInterval(3600)
        completion(Timeline(entries: [entry()], policy: .after(midnight)))
    }

    private func entry() -> CaptureEntry {
        let today = WidgetStore.key(for: Date())
        return CaptureEntry(date: Date(), tasks: (WidgetStore.load()?.tasks ?? []).filter { $0.day == today })
    }
}

struct CaptureWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CaptureEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                captureButton(.photo, "camera.fill", "拍照")
                captureButton(.record, "mic.fill", "录音")
                captureButton(.note, "square.and.pencil", "记一笔")
            }
            if entry.tasks.isEmpty {
                Text("今天没有任务清单").font(.caption).foregroundStyle(.secondary)
            } else {
                let done = entry.tasks.filter(\.done).count
                HStack {
                    Text("今天要做").font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(done)/\(entry.tasks.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ForEach(entry.tasks.prefix(family == .systemLarge ? 9 : 2), id: \.key) { task in
                    taskRow(task)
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
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func taskRow(_ task: WidgetTask) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(task.done ? Color.green : Color.secondary)
            Text(task.title)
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

struct CaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CaptureWidget", provider: CaptureProvider()) { entry in
            CaptureWidgetView(entry: entry)
        }
        .configurationDisplayName("工作留痕")
        .description("一点就拍照、录音、记一笔；今天的任务直接在这里勾。")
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
            Text("📡 今天 \(todayText)")
                .widgetBackground(Color.clear)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("📡 谁值遥测").font(.caption2)
                Text("今天 \(todayText)").font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                Text("明天 \(tomorrowText)").font(.caption2).lineLimit(1)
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
                    Text("WuMind AI").font(.caption2.weight(.semibold))
                }
                if snap.activeJobCount > 0 {
                    Text("\(snap.activeJobCount) 项任务生成中")
                        .font(.headline)
                        .lineLimit(1)
                } else if let title = snap.latestWorkTitle, !title.isEmpty {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                } else {
                    Text("点此快速提问")
                        .font(.headline)
                }
                Text(snap.conversationCount > 0 ? "历史对话 \(snap.conversationCount) 段" : "新对话 · 语音 · 创作")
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
                    Text("AI 对话 · 生图 · PPT")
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
                    Text("WuMind AI 快捷入口")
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
