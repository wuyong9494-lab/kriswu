import SwiftUI

/// 工作量均衡分析：有组别（组A–E）排班的人，这一周、这一个月谁干得多、谁干得少。
struct FairnessView: View {
    var embedded: Bool = false
    var onExportChange: ((StatsHubExport) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var weekOffset = 0
    @State private var year = DayKey.today.year
    @State private var month = DayKey.today.month
    @State private var untilToday = true
    @State private var csvFile: DutyCSVFile?
    @State private var weekReport: BalanceReport?
    @State private var monthReport: BalanceReport?

    private var weekLabel: String { weekOffset == 0 ? "本周" : "所选周" }

    private var weekDays: [DayKey] { Period.week(of: .today, offset: weekOffset) }

    private var monthDays: [DayKey] {
        let cal = Calendar.app
        let first = DayKey(year: year, month: month, day: 1)
        let count = cal.range(of: .day, in: .month, for: first.date(calendar: cal, hour: 12))?.count ?? 30
        return (1...count).map { DayKey(year: year, month: month, day: $0) }
    }

    private func usable(_ days: [DayKey], known: Set<DayKey>) -> [DayKey] {
        days.filter { known.contains($0) && (!untilToday || $0 <= .today) }
    }

    var body: some View {
        let today = DayKey.today
        let known = store.publishedDays
        let maxDay = untilToday ? today : max(today, known.max() ?? today)
        let canGoForwardWeek = weekDays.last.map { $0 < maxDay } ?? false
        let canGoForwardMonth = (year, month) < (maxDay.year, maxDay.month)
        let week = usable(weekDays, known: known)
        let monthKnown = usable(monthDays, known: known)
        let weekReport = self.weekReport ?? BalanceReport.empty
        let monthReport = self.monthReport ?? BalanceReport.empty
        List {
            if !ChinaHolidays.knownYears.contains(year) {
                Label("App 里还没有 \(year) 年的法定节假日，假期会被当成工作日算，请更新 App", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Section {
                Toggle("只算到今天", isOn: $untilToday)
                NavigationLink {
                    DutyBurdenView()
                } label: {
                    HStack(spacing: DS.Space.s) {
                        IconBadge(icon: "waveform.path.ecg", color: .pink, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("近 30 天值班负担明细").font(.subheadline.weight(.semibold))
                            Text("夜班、节假日值班与最长连续值班证据").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                ExpandableText(text: "比较的是这段时间有组别（组A–E）排班的人。工作量 = 值班（遥测）+ 日常（各组、调度等岗位）+ 出差，休息、调休、请假、值班交接前一律不算；关掉「只算到今天」时，已排好的未来几天也一并评估。")
            }
            Section {
                switcher(title: "\(weekDays[0].month)/\(weekDays[0].day) – \(weekDays[6].month)/\(weekDays[6].day)",
                         canGoForward: canGoForwardWeek,
                         back: { weekOffset -= 1 }, forward: { weekOffset += 1 })
                Summary(report: weekReport, empty: week.isEmpty ? "这一周还没有全员排班数据" : (self.weekReport == nil ? "正在计算…" : nil), range: rangeText(week))
            } header: {
                Text(weekLabel + "工作量")
            } footer: {
                Text("和平均差 2 天以上算偏多 / 偏少；点任意成员查看其详细排班。")
            }
            if !weekReport.rows.isEmpty {
                Section {
                    ForEach(weekReport.rows, id: \.name) { r in
                        NavigationLink { MemberScheduleView(name: r.name) } label: { RowView(row: r) }
                    }
                }
            }

            Section {
                switcher(title: "\(year)年\(month)月", canGoForward: canGoForwardMonth,
                         back: { moveMonth(-1) }, forward: { moveMonth(1) })
                Summary(report: monthReport, empty: monthKnown.isEmpty ? "这个月还没有全员排班数据" : (self.monthReport == nil ? "正在计算…" : nil), range: rangeText(monthKnown))
            } header: {
                Text(year == today.year && month == today.month ? "本月工作量" : "所选月工作量")
            } footer: {
                Text("和平均差 3 天以上算偏多 / 偏少；最多和最少差 1 天以内为均衡，3 天以内为基本均衡。")
            }
            if !monthReport.rows.isEmpty {
                Section {
                    ForEach(monthReport.rows, id: \.name) { r in
                        NavigationLink { MemberScheduleView(name: r.name) } label: { RowView(row: r) }
                    }
                }
            }
        }
        .task(id: "\(weekOffset)-\(year)-\(month)-\(untilToday)-\(store.dataRevision)-\(today)") {
            self.weekReport = nil
            self.monthReport = nil
            csvFile = nil
            onExportChange?(StatsHubExport())
            let roster = store.roster, matcher = store.matcher, members = store.rotationMembers
            let (w, m) = await Task.detached(priority: .userInitiated) {
                (WorkloadBalance.analyze(roster: roster, days: week, matcher: matcher, tolerance: 2, members: members, calendar: .app),
                 WorkloadBalance.analyze(roster: roster, days: monthKnown, matcher: matcher, tolerance: 3, members: members, calendar: .app))
            }.value
            guard !Task.isCancelled else { return }
            self.weekReport = w
            self.monthReport = m
            guard !w.rows.isEmpty || !m.rows.isEmpty else { return }
            let export = DutyCSVFile(name: "工作量均衡\(year)年\(month)月.csv", contents: .balance(
                w, "\(weekLabel)（\(rangeText(week) ?? "")）",
                m, "\(year)年\(month)月（\(rangeText(monthKnown) ?? "")）"
            ))
            csvFile = export
            onExportChange?(StatsHubExport(text: shareText(w, m), csvFile: export))
        }
        .appList()
        .navigationTitle(embedded ? "统计与洞察" : "工作量均衡")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ShareLink(item: shareText(weekReport, monthReport)) { Label("分享文字", systemImage: "text.alignleft") }
                        if let csvFile {
                            ShareLink(item: csvFile, preview: SharePreview(csvFile.name)) { Label("导出表格（Excel 能打开）", systemImage: "tablecells") }
                        }
                    } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .disabled(self.weekReport == nil || self.monthReport == nil)
                }
            }
        }
    }

    private func rangeText(_ days: [DayKey]) -> String? {
        guard let first = days.first, let last = days.last else { return nil }
        return "统计 \(first.dateText) – \(last.dateText)，共 \(days.count) 天"
            + (!untilToday && last > .today ? "（含已排好的以后几天）" : "")
    }

    private func switcher(title: String, canGoForward: Bool, back: @escaping () -> Void, forward: @escaping () -> Void) -> some View {
        PeriodPager(title: title, canGoForward: canGoForward, back: back, forward: forward)
    }

    private func moveMonth(_ delta: Int) {
        (year, month) = Period.shiftMonth(year: year, month: month, by: delta)
    }

    private func shareText(_ week: BalanceReport, _ month: BalanceReport) -> String {
        func block(_ title: String, _ r: BalanceReport) -> String {
            guard !r.rows.isEmpty else { return "\(title)：没有数据" }
            return "\(title)：\(r.verdict)\n" + r.findings.map { "· \($0)" }.joined(separator: "\n") + "\n"
                + r.rows.map { row in
                    let w = row.workload
                    return "\(row.name) \(w.workDays) 天（遥测 \(w.dutyDays)，组别 \(row.groupDays)，出差 \(w.tripDays)，休息 \(w.offDays)）"
                        + (row.level == .normal ? "" : " \(row.level.rawValue)")
                }.joined(separator: "\n")
        }
        let known = store.publishedDays
        return block("\(weekLabel)工作量（\(rangeText(usable(weekDays, known: known)) ?? "")）", week) + "\n\n"
            + block("\(year)年\(self.month)月工作量（\(rangeText(usable(monthDays, known: known)) ?? "")）", month)
    }
}

private struct Summary: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var store: AppStore
    let report: BalanceReport
    let empty: String?
    var range: String?

    var body: some View {
        if let empty {
            Text(empty).foregroundStyle(.secondary)
        } else if report.rows.isEmpty {
            Text("这段时间没有人排组别").foregroundStyle(.secondary)
        } else {
            if let range {
                Label(range, systemImage: "calendar")
                    .font(.subheadline.bold())
            }
            let summaryLayout = textSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            summaryLayout {
                Text(report.verdict)
                    .font(DS.Font.title)
                    .foregroundStyle(color)
                if textSize < .xxLarge { Spacer() }
                Chip(text: "相差 \(report.spread) 天", color: color)
            }
            WorkloadBarChart(items: report.rows.map { .init(name: $0.name, value: $0.workload.workDays, highlight: store.isMe($0.name),
                                                            present: $0.workload.presentDays) },
                             average: report.average)
                .padding(.vertical, DS.Space.xs)
            ForEach(report.findings, id: \.self) { line in
                Text(line).font(.subheadline)
            }
        }
    }

    private var color: Color {
        switch report.verdict {
        case "均衡": return DS.Palette.success
        case "基本均衡": return DS.Palette.warning
        default: return DS.Palette.danger
        }
    }
}

private struct RowView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var store: AppStore
    let row: BalanceReport.Row

    var body: some View {
        let w = row.workload
        let rowLayout = textSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 5))
        VStack(alignment: .leading, spacing: 4) {
            rowLayout {
                Avatar(name: row.name, size: 28)
                Text(row.name).font(DS.Font.headline)
                    .foregroundStyle(store.isMe(row.name) ? Color.accentColor : Color.primary)
                if let rest = store.settings.restBalance[row.name] {
                    Text("待休 \(rest)")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((rest < 0 ? DS.Palette.danger : DS.Palette.success).opacity(0.18), in: Capsule())
                        .foregroundStyle(rest < 0 ? DS.Palette.danger : DS.Palette.success)
                }
                if textSize < .xLarge { Spacer() }
                if row.level != .normal {
                    Text(row.level.rawValue)
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((row.level == .more ? Color.red : Color.blue).opacity(0.2), in: Capsule())
                }
                WorkPresentPair(work: w.workDays, present: w.presentDays)
            }
            Text("遥测 \(w.dutyDays) · 组别 \(row.groupDays) · 其它日常 \(max(0, w.regularDays - row.groupDays)) · 出差 \(w.tripDays)"
                 + (w.attendanceDays > 0 ? " · 上班 \(w.attendanceDays)（不算工作量）" : "")
                 + " · 休息 \(w.offDays)"
                 + (w.holidayDays > 0 ? " · 节假日放假 \(w.holidayDays)" : "")
                 + (w.unassignedDays > 0 ? " · 没排班 \(w.unassignedDays)" : ""))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(String(format: "较平均值 %+.1f 天", row.diff))
                .font(.caption)
                .foregroundStyle(row.level == .more ? .red : (row.level == .less ? .blue : .secondary))
        }
    }
}
