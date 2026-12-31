import SwiftUI

/// Uses the same membership and holiday rules as the monthly report.
struct DutyTrendPanel: View {
    @EnvironmentObject private var store: AppStore
    @State private var reports: [Int: AppStore.Workload] = [:]
    @State private var selected = ""
    @State private var quarterly = false
    @State private var loading = true
    @State private var comparing = ""
    @State private var showTelemetry = false
    let year: Int

    private var names: [String] {
        Set(reports.values.flatMap { $0.people.map(\.name) }).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private func totals(_ person: String) -> [DutyPeriodTotals] {
        let months: [DutyPeriodTotals] = reports.keys.sorted().compactMap { index in
            guard let report = reports[index], !report.days.isEmpty else { return nil }
            let rows = report.people.filter { person.isEmpty || $0.name == person }
            guard !rows.isEmpty else { return nil }
            return DutyPeriodTotals(id: index, work: rows.reduce(0) { $0 + $1.workDays },
                                    telemetry: rows.reduce(0) { $0 + $1.dutyDays }, covered: report.days.count)
        }
        return quarterly ? DutyPeriodTotals.quarters(from: months) : months
    }

    var body: some View {
        let people = names
        let main = totals(selected)
        let other = comparing.isEmpty ? [] : totals(comparing)
        let scale = max(1, (main + other).map(\.work).max() ?? 0)
        let peak = showTelemetry ? max(1, (main + other).map(\.telemetry).max() ?? 0) : scale
        List {
            Section {
                Picker("周期", selection: $quarterly) {
                    Text("月度").tag(false)
                    Text("季度").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("统计对象", selection: $selected) {
                    Text("全员合计").tag("")
                    ForEach(people, id: \.self) { Text($0).tag($0) }
                }
                if !selected.isEmpty {
                    Picker("对比成员", selection: $comparing) {
                        Text("不对比").tag("")
                        ForEach(people.filter { $0 != selected }, id: \.self) { Text($0).tag($0) }
                    }
                }
            } footer: {
                Text("仅统计截至今天的已发布班表。没有数据的月份不计为零。")
            }

            if loading {
                ProgressView("正在核对排班…")
            } else if main.isEmpty && other.isEmpty {
                Label("尚无这段时间的班表", systemImage: "calendar.badge.exclamationmark")
            } else {
                Section("年度概览") {
                    Picker("显示指标", selection: $showTelemetry) {
                        Text("工作人天").tag(false)
                        Text("遥测次数").tag(true)
                    }.pickerStyle(.segmented)
                    DutyPeriodChart(peak: peak, values: main, quarterly: quarterly, telemetry: showTelemetry,
                                    name: selected.isEmpty ? "全员" : selected, color: DS.Palette.accent)
                    if !comparing.isEmpty {
                        DutyPeriodChart(peak: peak, values: other, quarterly: quarterly, telemetry: showTelemetry,
                                        name: comparing, color: DS.Palette.vivid[2])
                    }
                    Text("对比成员共用刻度。短横线表示缺少班表，0 表示已统计且无记录。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Set((main + other).map(\.id)).sorted(), id: \.self) { index in
                    Section(quarterly ? "第 \(index) 季度" : "\(index) 月") {
                        measure(main.first { $0.id == index }, name: selected.isEmpty ? "全员" : selected,
                                maxDays: scale, color: DS.Palette.accent)
                        if !comparing.isEmpty {
                            measure(other.first { $0.id == index }, name: comparing, maxDays: scale, color: DS.Palette.vivid[2])
                        }
                    }
                }
            }
        }
        .appList()
        .navigationTitle("\(String(year)) 年工作量")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selected) { value in if value.isEmpty || value == comparing { comparing = "" } }
        .task(id: "\(year)-\(store.dataRevision)-\(DayKey.today)") {
            loading = true
            reports = [:]
            var values: [Int: AppStore.Workload] = [:]
            let months = Set(store.publishedDays.filter { $0.year == year && $0 <= .today }.map(\.month))
            for month in months.sorted() {
                guard !Task.isCancelled else { return }
                values[month] = await store.workloadInBackground(year: year, month: month)
            }
            guard !Task.isCancelled else { return }
            reports = values
            if !names.contains(selected) { selected = "" }
            if selected.isEmpty || !names.contains(comparing) { comparing = "" }
            loading = false
        }
    }

    @ViewBuilder private func measure(_ value: DutyPeriodTotals?, name: String, maxDays: Int, color: Color) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 7) {
                LabeledContent(name, value: "\(value.work) 人天").font(.headline.monospacedDigit())
                ProgressView(value: Double(value.work), total: Double(maxDays)).tint(color)
                    .accessibilityHidden(true)
                Text("遥测 \(value.telemetry) 次 · 班表覆盖 \(value.covered) 天")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            LabeledContent(name, value: "无记录")
        }
    }
}


private struct DutyPeriodChart: View {
    let peak: Int
    let values: [DutyPeriodTotals]
    let quarterly: Bool
    let telemetry: Bool
    let name: String
    let color: Color
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 35

    private func measure(_ value: DutyPeriodTotals) -> Int {
        telemetry ? value.telemetry : value.work
    }

    var body: some View {
        let slots = quarterly ? 4 : 12
        let unit = telemetry ? " 次" : " 人天"
        VStack(alignment: .leading, spacing: 10) {
            if let total = DutyPeriodTotals.total(values) {
                LabeledContent(name, value: String(measure(total)) + unit).font(.headline.monospacedDigit())
                Text("覆盖 " + String(total.covered) + " 天班表")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                LabeledContent(name, value: "暂无记录")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(1...slots, id: \.self) { index in
                        let number = values.first { $0.id == index }.map(measure)
                        let label = quarterly ? "Q" + String(index) : String(index) + "月"
                        VStack(spacing: 5) {
                            Text(number.map { String($0) } ?? "—")
                                .font(.caption.weight(.medium).monospacedDigit())
                            RoundedRectangle(cornerRadius: 4)
                                .fill(color)
                                .frame(width: 11, height: 65 * CGFloat(number ?? 0) / CGFloat(peak))
                            Text(label).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(minWidth: width)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(label)
                        .accessibilityValue(number.map { String($0) + unit } ?? "暂无记录")
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .accessibilityIdentifier("stats.yearTrend")
    }
}
