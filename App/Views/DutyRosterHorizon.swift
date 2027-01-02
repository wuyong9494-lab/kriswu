import SwiftUI

/// Today has its own shift card. The seven personal tiles cover tomorrow through
/// day +7, immediately before the two-week list. Managers also see today's totals.
@MainActor
struct DutyRosterHorizon: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var minimumWidth: CGFloat = 88
    @ScaledMetric(relativeTo: .body) private var symbolHeight: CGFloat = 22
    let start: DayKey
    var availableWidth: CGFloat = 0
    var manager = false
    var edit: ((DayKey) -> Void)?

    private struct Entry: Identifiable {
        let day: DayKey
        let offset: Int
        let name: String
        let symbol: String
        let color: Color
        let conflicts: Int
        var id: DayKey { day }
        var weekday: String { offset == 0 ? "今天" : offset == 1 ? "明天" : day.weekdayText }
        var shortDate: String { offset < 2 ? weekday : "\(day.month)/\(day.day)" }
    }

    private var stale: Bool {
        store.syncLooksBroken || store.settings.syncState?.isFailure == true || store.pendingScheduleReview != nil
    }

    private func entry(_ offset: Int) -> Entry {
        let day = start.adding(days: offset, calendar: .app)
        let known = store.publishedDays.contains(day)
        let summary = DutyRosterStrip.evidence(rows: store.dayRoster(day), matcher: store.matcher,
                                               published: known, stale: stale)
        let fallback = stale ? "待核" : "未发布"
        let placeholder = stale ? "questionmark.circle" : "minus"
        if manager {
            return Entry(day: day, offset: offset, name: known ? "\(summary.telemetry.count) 遥测" : fallback,
                         symbol: known ? "antenna.radiowaves.left.and.right" : placeholder,
                         color: known ? DS.Palette.accent : DS.Palette.iconSecondary, conflicts: summary.conflicts.count)
        }
        let covered = store.isCovered(day)
        let raw = store.shift(on: day)
        let display = ShiftDisplay.resolved(raw: raw, covered: covered && !stale, matcher: store.matcher)
        let handover = DayRules.parts(raw, matcher: store.matcher) == [.handover]
        let symbol = handover ? "arrow.left.arrow.right" : (display?.symbol ?? placeholder)
        let name = DutyRosterStrip.status(assigned: display?.name, covered: covered, stale: stale)
        return Entry(day: day, offset: offset, name: name, symbol: symbol,
                     color: display?.color ?? DS.Palette.iconSecondary, conflicts: summary.conflicts.count)
    }

    var body: some View {
        let entries = (0...7).map { entry($0) }
        let conflicts = entries.filter { $0.conflicts > 0 }
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            header
            if stale {
                Label(store.pendingScheduleReview != nil ? "有变更待核" : "上次排班待核",
                      systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(DS.Palette.warning)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: DS.Space.s) {
                    ForEach(entries.dropFirst(manager ? 0 : 1)) { item in
                        tile(item)
                    }
                }
            }
            .id(start)
            if !conflicts.isEmpty {
                // A conflict counts people on the whole roster, not this person's shifts.
                let counts = conflicts.map { "\($0.shortDate) \($0.conflicts) 人" }.joined(separator: "、")
                Label("全员岗位冲突 · " + counts, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.roster.horizon")
    }

    private var header: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
        return layout {
            Text(manager ? "近期排班" : "我的七天")
                .font(DS.Font.headline)
                .foregroundStyle(DS.Palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if !manager {
                NavigationLink { DayRosterView(day: start) } label: {
                    HStack(spacing: DS.Space.xxs) {
                        Text("今日值班表")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Palette.accent)
                .accessibilityIdentifier("today.week.0")
                if let edit, !store.settings.todayCardOrder.isEmpty {
                    Button { edit(start) } label: {
                        Image(systemName: "square.and.pencil")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Palette.accent)
                    .accessibilityLabel("查看与编辑我的班次")
                    .accessibilityIdentifier("today.week.edit")
                }
            }
        }
        .padding(.horizontal, DS.Space.xxs)
    }

    private func tile(_ item: Entry) -> some View {
        let featured = item.offset == (manager ? 0 : 1)
        let holiday = ChinaHolidays.isHoliday(item.day)
        let shape = RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
        let slot = ((availableWidth - 6 * DS.Space.s) / 7).rounded(.down)
        let width = max(slot, minimumWidth)
        let symbol = item.color.blended(with: DS.Palette.textPrimary, 0.26)
        let date = item.day.day == 1 ? "\(item.day.month)/1" : "\(item.day.day)"
        return NavigationLink { DayRosterView(day: item.day) } label: {
            VStack(spacing: DS.Space.xxs) {
                Text(item.weekday)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(holiday ? DS.Palette.danger : DS.Palette.textSecondary)
                Text(date)
                    .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                Image(systemName: item.symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(symbol)
                    .frame(height: symbolHeight)
                    .padding(.top, DS.Space.xs)
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(DS.Palette.textPrimary)
            .padding(.horizontal, DS.Space.xs)
            .padding(.vertical, DS.Space.m)
            .frame(minWidth: width, maxWidth: max(width, availableWidth * 0.75))
            .fixedSize(horizontal: true, vertical: false)
            .background(featured ? DS.Palette.accentSoft : DS.Palette.cardSurface, in: shape)
            .overlay(shape.strokeBorder(featured ? DS.Palette.accent.opacity(0.28) : DS.Palette.hairline, lineWidth: 0.75))
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(item.day.dateText)，\(item.name)" + (holiday ? "，节假日" : "")
                            + (item.conflicts > 0 ? "，全员岗位冲突 \(item.conflicts) 人" : ""))
        .accessibilityHint(manager ? "查看当天值班表" : "点按查看值班表，长按编辑当天班次")
        .accessibilityIdentifier("today.week.\(item.offset)")
        .contextMenu {
            if !manager, let edit {
                Button("查看与编辑当天班次") { edit(item.day) }
            }
        }
    }
}
