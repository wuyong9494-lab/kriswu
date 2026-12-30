import SwiftUI

/// Uses the same membership and holiday rules as the monthly report.
struct DutyTrendPanel: View {
    @EnvironmentObject private var store: AppStore
    @State private var reports: [Int: AppStore.Workload] = [:]
    @State private var selected = ""
    @State private var quarterly = false
    @State private var loading = true
    @State private var comparing = ""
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
