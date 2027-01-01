import SwiftUI

private typealias AuditRow = DutyOrbitAudit.Row

private func auditTime(_ time: Date) -> String {
    time.formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute().second())
}

private func auditDuration(_ seconds: Double) -> String {
    if seconds > 0 && seconds < 0.1 { return "不足 0.1 秒" }
    let tenths = Int((seconds * 10).rounded())
    let rest = String(format: "%.1f 秒", Double(tenths % 600) / 10)
    return tenths >= 600 ? "\(tenths / 600) 分 " + rest : rest
}

private extension DutyOrbitAudit.Coverage {
    var tint: Color {
        switch self {
        case .complete: return DS.Palette.success
        case .partial, .outside: return DS.Palette.warning
        case .unknown: return DS.Palette.textSecondary
        }
    }
}

@MainActor
struct DutyOrbitAuditView: View {
    let passes: DutyPlanner.Passes
    let data: DutyGlobe.Dataset
    let source: String
    let epochs: [String: Date]
    let minimum: Double
    @Binding var settings: DutyOrbitAudit.Settings
    let replay: (Date, DutyGlobe.Track?, DutyGlobe.Station?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [AuditRow]?
    @State private var filter: DutyOrbitAudit.Coverage?
    @State private var error: String?
    @State private var revision = 0

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    VStack(spacing: 12) {
                        Text(error)
                        Button("重新核对") { revision += 1 }.buttonStyle(.bordered)
                    }
                } else if let rows { report(rows) }
                else { ProgressView("正在核对 \(passes.events.count) 个计划时段") }
            }
            .navigationTitle("整批过境核对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { Button("完成") { dismiss() } }
            }
        }
        .task(id: revision) { await run() }
    }

    private func run() async {
        error = nil
        rows = nil
        let batch = passes, snapshot = data, angle = minimum, config = settings
        let work = Task.detached(priority: .userInitiated) {
            try DutyOrbitAudit.compare(passes: batch, data: snapshot, minimum: angle, settings: config)
        }
        do {
            let result = try await withTaskCancellationHandler(operation: {
                try await work.value
            }, onCancel: { work.cancel() })
            if !Task.isCancelled { rows = result }
        } catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = "核对未完成，请检查星历或缩短时段。" } }
    }

    private func report(_ rows: [AuditRow]) -> some View {
        let displayed = rows.filter { filter == nil || filter == $0.coverage }
        return List {
            Section {
                Label(source + " · WGS84", systemImage: "globe.asia.australia")
                if let date = passes.batchDate {
                    LabeledContent("计划导入", value: auditTime(date))
                }
                LabeledContent("最低仰角", value: String(format: "%.1f°", minimum))
                if !settings.horizons.isEmpty {
                    Text("另有 \(settings.horizons.count) 站启用分方位遮挡角")
                }
                if passes.missingStart > 0 {
                    Text("\(passes.missingStart) 条缺少开始时间，未进入核对。")
                        .foregroundStyle(DS.Palette.warning)
                }
            } footer: {
                Text("本机时间 · 只核对几何可见性，不改变数传计划或执行状态。点圈次查看时段差异，或手动选择别名和遮挡角。")
            }
            Section {
                Menu {
                    Button("全部 \(rows.count)") { filter = nil }
                    ForEach(DutyOrbitAudit.Coverage.allCases, id: \.self) { state in
                        Button(state.rawValue + " · \(rows.filter { $0.coverage == state }.count)") { filter = state }
                    }
                } label: {
                    HStack {
                        Label(filter?.rawValue ?? "全部圈次", systemImage: "line.3.horizontal.decrease.circle")
                        Spacer()
                        Text("\(displayed.count) / \(rows.count)").monospacedDigit()
                        Image(systemName: "chevron.down")
                    }.frame(minHeight: 44)
                }
                if displayed.isEmpty { Text("这个分类中没有圈次").foregroundStyle(.secondary) }
                ForEach(displayed) { row in
                    NavigationLink {
                        DutyOrbitAuditDetail(row: row, data: data, source: source, epochs: epochs,
                                             minimum: minimum, settings: settings, replay: replay) { changes in
                            settings = changes
                            filter = nil
                            revision += 1
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row.pass.title).font(.headline)
                            Text(auditTime(row.pass.start) + (row.pass.row.orbit.isEmpty ? "" : " · \(row.pass.row.orbit) 圈"))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            Text(summary(row)).font(.subheadline.weight(.medium)).foregroundStyle(row.coverage.tint)
                        }.padding(.vertical, 4)
                    }
                }
            }
        }
    }

    private func summary(_ row: AuditRow) -> String {
        if let issue = row.problem { return row.coverage.rawValue + " · " + issue }
        if let gap = row.missingSeconds, gap > 0 { return row.coverage.rawValue + " · 未覆盖 " + auditDuration(gap) }
        return row.coverage.rawValue
    }
}

@MainActor
private struct DutyOrbitAuditDetail: View {
    let row: AuditRow
    let data: DutyGlobe.Dataset
    let source: String
    let epochs: [String: Date]
    let minimum: Double
    let settings: DutyOrbitAudit.Settings
    let replay: (Date, DutyGlobe.Track?, DutyGlobe.Station?) -> Void
    let apply: (DutyOrbitAudit.Settings) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        List {
            Section {
                Text(row.pass.title).font(.headline)
                if !row.pass.row.orbit.isEmpty { LabeledContent("圈次", value: row.pass.row.orbit) }
                Text(row.coverage.rawValue).font(.title3.bold()).foregroundStyle(row.coverage.tint)
                if let problem = row.problem {
                    Text(problem).foregroundStyle(.secondary)
                } else if let end = row.pass.end {
                    AuditTimeline(row: row, end: end)
                    if let missing = row.missingSeconds, missing > 0 {
                        LabeledContent("合计未覆盖", value: auditDuration(missing))
                    }
                }
            }
            Section {
                LabeledContent("卫星", value: row.track?.name ?? "未匹配")
                LabeledContent("站点", value: row.station?.name ?? "未匹配")
                if let point = row.station?.point {
                    Text(point.orbitLabel + String(format: " · 椭球高 %.1f 米", point.altitude * 1000))
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button { editing = true } label: {
                    Label("核对别名与站点遮挡角", systemImage: "slider.horizontal.3")
                        .frame(minHeight: 44)
                }
            }
            Section("计划时段 · 本机时间") {
                jump("计划开始", row.pass.start)
                if let end = row.pass.end { jump("计划结束", end) }
            }
            if !row.uncovered.isEmpty {
                Section("未覆盖时段") {
                    ForEach(row.uncovered, id: \.lowerBound) { gap in
                        Button { replay(gap.lowerBound, row.track, row.station) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(auditTime(gap.lowerBound) + " – " + auditTime(gap.upperBound))
                                Text(auditDuration(gap.upperBound.timeIntervalSince(gap.lowerBound)))
                                    .foregroundStyle(.secondary)
                            }.font(.subheadline.monospacedDigit()).frame(minHeight: 44)
                        }
                    }
                }
            }
            ForEach(row.windows) { window in
                Section("可见窗口 · 最高 " + String(format: "%.2f°", window.elevation)) {
                    jump(window.clippedStart ? "截取起点" : "进入", window.start)
                    jump("最高点", window.peak)
                    jump(window.clippedEnd ? "截取终点" : "离开", window.end)
                }
            }
            provenance
        }
        .navigationTitle("圈次核对")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) {
            DutyOrbitAuditEditor(row: row, data: data, settings: settings) { updates in
                editing = false
                dismiss()
                apply(updates)
            }
        }
    }

    private var provenance: some View {
        Section {
            LabeledContent("计算依据", value: source)
            if let track = row.track, let first = track.samples.first, let last = track.samples.last {
                Text("轨道起止 · UTC").font(.subheadline)
                Text(first.date.ISO8601Format() + " – " + last.date.ISO8601Format()).font(.footnote.monospacedDigit())
                if let key = track.name.split(separator: " ").last, let epoch = epochs[String(key)] {
                    Text("TLE 历元 " + epoch.ISO8601Format()).font(.footnote.monospacedDigit())
                    if abs(row.pass.start.timeIntervalSince(epoch)) > 172800 {
                        Text("计划距历元超过 48 小时，请核对更新的根数。").foregroundStyle(DS.Palette.warning)
                    }
                }
            }
            LabeledContent("最低仰角", value: String(format: "%.1f°", minimum))
            if let name = row.station?.name, let mask = settings.horizons[name] {
                Text("正北起顺时针每 45° 的遮挡角")
                Text(mask.sectors.map { "\($0)°" }.joined(separator: " · ")).font(.subheadline.monospacedDigit())
            } else { Text("未设遮挡角，仅用统一仰角。") }
        } footer: {
            Text("可见窗口最多向计划两侧各延伸 10 分钟。截取边界不等于实际出入时刻。点时间回看离线地球，分方位遮挡只用于本次核对。")
        }
    }

    private func jump(_ title: String, _ date: Date) -> some View {
        Button { replay(date, row.track, row.station) } label: {
            LabeledContent(title, value: auditTime(date)).monospacedDigit().frame(minHeight: 44)
        }
    }
}

private struct AuditTimeline: View {
    let row: AuditRow
    let end: Date

    var body: some View {
        let first = min(row.pass.start, row.windows.first?.start ?? row.pass.start)
        let last = max(end, row.windows.last?.end ?? end)
        VStack(alignment: .leading, spacing: 6) {
            Text("计划")
            line([row.pass.start...end], first, last, DS.Palette.accent)
            Text(row.windows.isEmpty ? "未见可见窗口" : "几何可见")
            line(row.windows.map { $0.start...$0.end }, first, last, DS.Palette.success)
            ViewThatFits(in: .horizontal) {
                HStack { Text(auditTime(first)); Spacer(); Text(auditTime(last)) }
                VStack(alignment: .leading) { Text(auditTime(first)); Text(auditTime(last)) }
            }.foregroundStyle(.secondary).monospacedDigit()
        }.font(.footnote)
    }

    private func line(_ segments: [ClosedRange<Date>], _ start: Date, _ finish: Date, _ tint: Color) -> some View {
        GeometryReader { geo in
            let unit = geo.size.width / CGFloat(finish.timeIntervalSince(start))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.12))
                ForEach(segments, id: \.lowerBound) { range in
                    RoundedRectangle(cornerRadius: 3).fill(tint)
                        .frame(width: CGFloat(range.upperBound.timeIntervalSince(range.lowerBound)) * unit)
                        .offset(x: CGFloat(range.lowerBound.timeIntervalSince(start)) * unit)
                }
            }
        }.frame(height: 12).accessibilityHidden(true)
    }
}

@MainActor
private struct DutyOrbitAuditEditor: View {
    let row: AuditRow
    let data: DutyGlobe.Dataset
    let settings: DutyOrbitAudit.Settings
    let apply: (DutyOrbitAudit.Settings) -> Void
    @State private var satellite: String
    @State private var station: String
    @State private var horizons: [String: DutyGlobeAccess.Horizon]
    @Environment(\.dismiss) private var dismiss

    init(row: AuditRow, data: DutyGlobe.Dataset, settings: DutyOrbitAudit.Settings,
         apply: @escaping (DutyOrbitAudit.Settings) -> Void) {
        self.row = row
        self.data = data
        self.settings = settings
        self.apply = apply
        _satellite = State(initialValue: settings.satellites[.init(row.pass.row)] ?? "")
        _station = State(initialValue: settings.stations[row.pass.row.station] ?? "")
        _horizons = State(initialValue: settings.horizons)
    }

    private var site: DutyGlobe.Station? {
        let name = station.isEmpty ? row.pass.row.station : station
        let options = data.stations.filter { $0.name == name }
        return options.count == 1 ? options.first : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("计划卫星", value: row.pass.satellite)
                    if !row.pass.row.satelliteID.isEmpty { LabeledContent("计划编号", value: row.pass.row.satelliteID) }
                    Picker("对应轨迹", selection: $satellite) {
                        Text("按原文匹配").tag("")
                        ForEach(data.tracks) { track in Text(track.name).tag(track.name) }
                    }.pickerStyle(.navigationLink)
                    LabeledContent("计划站点", value: row.pass.row.station)
                    Picker("对应站点", selection: $station) {
                        Text("按原文匹配").tag("")
                        ForEach(data.stations) { item in Text(item.name).tag(item.name) }
                    }.pickerStyle(.navigationLink)
                    if let site {
                        Text(site.point.orbitLabel + String(format: " · 椭球高 %.1f 米", site.point.altitude * 1000))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("别名用于本批同名同编号的卫星、同名站点。退出地球或更换资料后清除。缺失的原始字段需在计划中核实。")
                }
                if let site { maskSection(site.name) }
            }
            .navigationTitle("核对条件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("重新核对") {
                        var changes = settings
                        changes.satellites[.init(row.pass.row)] = satellite.isEmpty ? nil : satellite
                        changes.stations[row.pass.row.station] = station.isEmpty ? nil : station
                        changes.horizons = horizons
                        apply(changes)
                    }
                }
            }
        }
    }

    private func maskSection(_ name: String) -> some View {
        Section {
            Toggle("启用分方位遮挡", isOn: Binding(
                get: { horizons[name] != nil },
                set: { horizons[name] = $0 ? DutyGlobeAccess.Horizon(Array(repeating: 0, count: 8)) : nil }
            ))
            if let mask = horizons[name] {
                ForEach(0..<8, id: \.self) { i in
                    Stepper(value: sector(name, i), in: 0...89) {
                        Text("\(i * 45)°–\((i + 1) * 45)°　\(mask.sectors[i])°").monospacedDigit()
                    }
                }
            }
        } header: {
            Text(name)
        } footer: {
            Text("仅使用已核准的站点资料。方位从真北顺时针计算，各区间含起点不含终点。取遮挡角和最低仰角中较大值。启用时按不超过 1 秒步长扫描，仅用于几何估算。")
        }
    }

    private func sector(_ name: String, _ i: Int) -> Binding<Int> {
        Binding(get: { horizons[name]?.sectors[i] ?? 0 }, set: { angle in
            guard var values = horizons[name]?.sectors else { return }
            values[i] = angle
            horizons[name] = DutyGlobeAccess.Horizon(values)
        })
    }
}
