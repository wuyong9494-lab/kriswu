import SwiftUI
import WidgetKit

private struct PassEntry: TimelineEntry {
    let date: Date
    let window: WidgetPassWindow?
    let stale: Bool

    var active: Bool { window.map { $0.start <= date } ?? false }
    var boundary: Date? { active ? window?.end : window?.start }
}

private struct PassProvider: TimelineProvider {
    func placeholder(in context: Context) -> PassEntry {
        let now = Date()
        return PassEntry(date: now, window: nil, stale: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (PassEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: Date(), snapshot: WidgetStore.load()))
    }

    private func entry(at date: Date, snapshot: WidgetSnapshot?) -> PassEntry {
        guard let snapshot, snapshot.hasValidPassBatch(at: date), let expiry = snapshot.passExpiresAt else {
            return PassEntry(date: date, window: nil, stale: snapshot?.passWindows?.isEmpty == false)
        }
        let next = snapshot.passWindows?.first { window in
            guard let end = window.end else { return false }
            return end > date && end > window.start && window.start < expiry
        }
        return PassEntry(date: date, window: next, stale: false)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PassEntry>) -> Void) {
        let snapshot = WidgetStore.load()
        let now = Date()
        let horizon = now.addingTimeInterval(86400)
        var times: Set<Date> = [now]
        if let snapshot, snapshot.hasValidPassBatch(at: now), let expiry = snapshot.passExpiresAt {
            if expiry > now { times.insert(expiry) }
            for window in snapshot.passWindows ?? [] {
                for date in [window.start, window.end].compactMap({ $0 }) where date > now && date < min(expiry, horizon) {
                    times.insert(date)
                }
            }
        }
        let entries = times.sorted().map { entry(at: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private struct PassClock: View {
    @Environment(\.widgetFamily) private var family
    let entry: PassEntry

    var body: some View {
        let locked = family == .accessoryRectangular
        HStack(spacing: 12) {
            clock(locked)
            if family == .systemMedium && !WidgetStore.isExternalRestricted {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    shortcut("三维地球", "globe.asia.australia.fill", "globe")
                    shortcut("值班推演", "calendar.badge.clock", "duty-plan")
                }
            }
        }
        .widgetPadding()
        .widgetBackground(locked ? Color.clear : Color.indigo.opacity(0.12))
        .widgetURL(URL(string: "shiftreminder://day/\(WidgetStore.key(for: entry.window?.start ?? entry.date))"))
    }

    @ViewBuilder
    private func shortcut(_ title: String, _ symbol: String, _ host: String) -> some View {
        if let url = URL(string: "shiftreminder://" + host) {
            Link(destination: url) {
                Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }

    private func clock(_ locked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("过境计划", systemImage: "antenna.radiowaves.left.and.right").font(.caption.bold())
            if WidgetStore.isExternalRestricted || (locked && !WidgetStore.showsLockDetails) {
                Text("打开值班查看").font(.callout)
            } else if let date = entry.boundary, date > entry.date {
                if !locked { Spacer(minLength: 0) }
                Text(entry.active ? "距结束" : "距开始").font(.caption2).foregroundStyle(.secondary)
                Text(timerInterval: entry.date...date, countsDown: true)
                    .font(locked ? .headline : .title2.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65).privacySensitive()
                if !locked {
                    Text(date, style: .time).font(.caption).foregroundStyle(.secondary).privacySensitive()
                }
            } else {
                Text(entry.stale ? "请刷新计划" : "暂无过境安排").font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PassCountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PassCountdownWidget", provider: PassProvider()) { PassClock(entry: $0) }
            .configurationDisplayName("过境倒计时")
            .description("查看下一次过境倒计时。中号组件可直达三维地球和值班推演。")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
