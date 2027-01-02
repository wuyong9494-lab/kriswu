import SwiftUI

@MainActor
struct DutyOrbitResults: View {
    typealias Window = DutyGlobeAccess.Window
    typealias Replay = DutyOrbitResult.Replay
    enum Layout: String, CaseIterable { case time = "时间", track = "卫星", station = "站点", gantt = "甘特" }
    let result: DutyOrbitResult
    let replay: (Replay, Date) -> Void

    @State private var layout: Layout = .time
    @State private var sort = 0
    @State private var intervals = 0
    @State private var forecast: DutyGlobe.Station?
    @State private var sky: Window?
    @State private var pending: (Replay, Date)?
    @Environment(\.dynamicTypeSize) private var size
    @ObservedObject private var account = AppAccountManager.shared

    private var output: DutyPassAnalysis.Output { result.output }
    private var windows: [Window] { result.report.windows }
    private var sorted: [Window] {
        guard sort != 0 else { return windows }
        return windows.sorted {
            if sort == 1, $0.elevation != $1.elevation { return $0.elevation > $1.elevation }
            if sort == 2, $0.rangeKM != $1.rangeKM { return $0.rangeKM < $1.rangeKM }
            if sort == 3 {
                let a = output.geometry[$0.id]?.minimumKM ?? .infinity
                let b = output.geometry[$1.id]?.minimumKM ?? .infinity
                if a != b { return a < b }
            }
            return $0.start < $1.start
        }
    }

    var body: some View {
        List {
            summary
            switch layout {
            case .time:
                ForEach(sorted) { window in details(window) }
            case .track, .station:
                grouped
            case .gantt:
                chart
            }
        }
        .appList()
        .sheet(item: $forecast) { site in
            DutyCloudCoverPanel(point: site.point, windows: windows.filter {
                $0.station.point.latitude == site.point.latitude && $0.station.point.longitude == site.point.longitude
                && $0.station.point.altitude == site.point.altitude
            })
        }
        .sheet(item: $sky, onDismiss: {
            if let (focus, time) = pending {
                pending = nil
                replay(focus, time)
            }
        }) { w in
            DutySkyView(data: .init(tracks: output.tracks, stations: output.sites), source: output.source,
                        date: w.peak, target: w.station, selected: w.track, minimum: result.minimum) { satellite, station, time in
                pending = (Replay(track: satellite, station: station), time)
            }
        }
    }

    private var summary: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(windows.count) 个窗口 · 仰角 ≥ \(Int(result.minimum))°", systemImage: "clock")
                    .font(.headline).accessibilityIdentifier("duty.orbit.count")
                Text(result.query).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if !result.report.unavailable.isEmpty {
                Text("无连续星历 · " + result.report.unavailable.joined(separator: "、")).foregroundStyle(DS.Palette.warning)
            }
            if !result.report.partial.isEmpty {
                Text("星历仅覆盖部分时段 · " + result.report.partial.joined(separator: "、")).foregroundStyle(DS.Palette.warning)
            }
            if windows.isEmpty {
                if output.tracks.count == result.report.unavailable.count {
                    Text("所选时段没有可计算的星历，请更换时段或数据。")
                } else {
                    Text("在可计算的时段内没有符合条件的窗口。可调整起止时间或降低最低仰角。")
                }
            } else {
                Picker("查看方式", selection: $layout) {
                    ForEach(Layout.allCases, id: \.self) { style in Text(style.rawValue).tag(style) }
                }.pickerStyle(.segmented).accessibilityIdentifier("duty.pass.layout")
            }
            if !windows.isEmpty || !output.isExample {
                let stack = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                stack { controls }
            }
        } footer: {
            Text("本机时间 · \(TimeZone.current.identifier)。点时刻回看。仅显示星历与查询范围内的几何可见时段。")
        }
    }

    @ViewBuilder private var controls: some View {
        if layout != .gantt && !windows.isEmpty {
            Picker("排序", selection: $sort) {
                Text("最早进入").tag(0)
                Text("最高仰角").tag(1)
                Text("峰值斜距").tag(2)
                Text("最近斜距").tag(3)
            }.pickerStyle(.menu)
        }
        if !output.isExample && !AppStore.isDemo && !account.isExternalRestricted {
            OrbitSave(title: "导出", name: "Pass-UTC", formats: windows.isEmpty ?
                      ["xlsx","pdf"] : ["xlsx","csv","pdf","kml"]) { [output] format in
                if format == "kml" { return try output.kml() }
                let sheets = try output.sheets()
                if format == "csv" { return DutyOrbitExchange.csv(sheets[0]) }
                if format == "pdf" { return try OrbitPDF.render(sheets, title: "过境分析") }
                return WuMindXLSXExporter.makeWorkbook(sheets: sheets)
            }
        }
    }

    @ViewBuilder private var grouped: some View {
        let byTrack = layout == .track
        let groups = Dictionary(grouping: sorted) { byTrack ? $0.track : $0.station.name }
        let names = byTrack ? output.tracks.map(\.name) : output.sites.map(\.name)
        ForEach(names, id: \.self) { name in
            let items = groups[name] ?? []
            Section {
                if items.isEmpty {
                    let missing = byTrack && result.report.unavailable.contains(name)
                    Text(missing ? "无连续星历" : "已计算时段内无窗口").foregroundStyle(.secondary)
                }
                ForEach(items) { window in details(window) }
            } header: {
                Text("\(name) · \(items.count) 个窗口").textCase(nil)
            }
        }
    }

    @ViewBuilder private var chart: some View {
        let summary = output.summary
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("最多同时可见 \(summary.maximumCount) 组").font(.headline)
                Text("可见并集 \(duration(summary.covered)) · 重叠 \(duration(summary.simultaneous))")
                    .font(.subheadline.monospacedDigit())
                if intervals == 0 {
                    Text("橙色窗口与其他星站组合有重叠，短窗口放大至可见宽度。")
                        .font(.caption).foregroundStyle(.secondary)
                } else if intervals == 2 {
                    Text("间隔包含查询首尾，缺测也可能形成空档，不代表实际设备空闲。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("甘特图范围", selection: $intervals) {
                Text("窗口").tag(0)
                Text("重叠").tag(1)
                Text("间隔").tag(2)
            }.pickerStyle(.segmented).accessibilityIdentifier("duty.pass.intervals")
        }
        Section {
            if intervals == 0 {
                ForEach(windows) { w in
                    DutyPassGanttRow(window: w, interval: output.interval,
                                     overlap: summary.overlaps.contains(w.id)) {
                        replay(Replay(track: w.track, station: w.station), w.peak)
                    }
                }
            } else {
                let ranges = intervals == 1 ? summary.intersections : summary.gaps
                if ranges.isEmpty {
                    Text(intervals == 1 ? "已计算窗口互不重叠" : "已计算窗口覆盖查询全程").foregroundStyle(.secondary)
                }
                ForEach(ranges, id: \.lowerBound) { span in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(duration(span.upperBound.timeIntervalSince(span.lowerBound))).font(.headline.monospacedDigit())
                        Text(dutyPassDate(span.lowerBound) + " — " + dutyPassDate(span.upperBound))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack {
                Text(dutyPassDate(output.interval.lowerBound))
                Spacer()
                Text(dutyPassDate(output.interval.upperBound))
            }.font(.caption2.monospacedDigit())
        }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 1 { return "< 1 秒" }
        return String(format: "%02d:%02d:%02d", Int(seconds) / 3600, Int(seconds) / 60 % 60, Int(seconds) % 60)
    }

    private func details(_ w: Window) -> some View {
        let geometry = output.geometry[w.id]
        let title = layout == .track ? w.station.name : layout == .station ? w.track : w.track + " · " + w.station.name
        let buttons = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
        return VStack(alignment:.leading,spacing:10) {
            Text((layout == .track ? "" : "🛰️  ") + title).font(.headline)
            buttons {
                Text(String(format:"峰值 %.2f°",w.elevation)).font(.title3.bold())
                    .foregroundStyle(DS.Palette.textPrimary)
                if size < .xxLarge { Spacer(minLength:2) }
                Text(String(format:"峰值斜距 %.1f km",w.rangeKM))
                    .font(.subheadline).foregroundStyle(.secondary)
            }.monospacedDigit()
            DutyWindowMarker(window:w,instant:w.peak,tint:DS.Palette.accent)
            buttons {
                instant(w.clippedStart ? "起点截断" : "入站",w.start,w)
                instant("最高点",w.peak,w)
                instant(w.clippedEnd ? "终点截断" : "出站",w.end,w)
            }
            Text(String(format:"几何可见 %.1f 秒",w.end.timeIntervalSince(w.start)) + " · 本机时间")
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            if let geometry {
                Button {
                    replay(Replay(track: w.track, station: w.station), geometry.closest)
                } label: {
                    HStack {
                        Label(String(format: "最近 %.2f km", geometry.minimumKM), systemImage: "scope")
                        Spacer()
                        Text(geometry.closest, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second().secondFraction(.fractional(3)))
                    }.font(.subheadline.monospacedDigit()).frame(minHeight: 44)
                }.buttonStyle(.borderless).accessibilityIdentifier("duty.pass.nearest")
                Text("起止方位 \(azimuth(geometry.entryAzimuth)) → \(azimuth(geometry.exitAzimuth)) · \(geometry.direction ?? "方向未定")")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("未能确定最近斜距和方向").font(.footnote).foregroundStyle(.secondary)
            }
            buttons {
                Button { sky = w } label: {
                    Label("天空视图", systemImage: "scope").frame(minHeight: 44)
                }.buttonStyle(.borderless).accessibilityIdentifier("duty.pass.sky")
                if !AppStore.isDemo && !account.isExternalRestricted {
                    Button { forecast = w.station } label: {
                        Label("比较各圈云量", systemImage: "cloud.sun").frame(minHeight: 44)
                    }.buttonStyle(.borderless)
                }
            }.font(.subheadline)
        }.padding(.vertical, 4)
    }

    private func azimuth(_ value: Double?) -> String {
        value.map { String(format: "%.2f°", $0) } ?? "未定"
    }

    private func instant(_ title: String, _ date: Date, _ window: Window) -> some View {
        Button { replay(Replay(track: window.track, station: window.station), date) } label: {
            VStack(spacing: 3) {
                Text(title).font(.caption)
                Text(date, format: .dateTime.month().day()).font(.caption2)
                Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.vertical,4)
            .foregroundStyle(title == "最高点" ? Color.white : Color(light:0x124DB5,dark:0xB4D2FF))
            .background(title == "最高点" ? Color(light:0x184FB0,dark:0x224C95) : DS.Palette.accentSoft,
                        in:RoundedRectangle(cornerRadius:13,style:.continuous))
        }.buttonStyle(.borderless)
        .accessibilityIdentifier(title == "最高点" ? "duty.orbit.peak" : "duty.orbit.edge")
    }
}

private struct DutyPassGanttRow: View {
    let window: DutyGlobeAccess.Window
    let interval: ClosedRange<Date>
    let overlap: Bool
    let replay: () -> Void

    var body: some View {
        Button(action: replay) {
            VStack(alignment: .leading, spacing: 6) {
                Text(window.track + " · " + window.station.name).font(.subheadline.weight(.medium))
                GeometryReader { proxy in
                    let seconds = interval.upperBound.timeIntervalSince(interval.lowerBound)
                    let span = proxy.size.width
                    let dx = span * CGFloat(window.start.timeIntervalSince(interval.lowerBound) / seconds)
                    let duration = window.end.timeIntervalSince(window.start)
                    let width = min(span, max(4, span * CGFloat(duration / seconds)))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.12))
                        ForEach(1...3, id: \.self) { index in
                            Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 1).offset(x: span * CGFloat(index) / 4)
                        }
                        Capsule().fill(overlap ? DS.Palette.warning : DS.Palette.accent)
                            .frame(width: width).offset(x: min(dx, span - width))
                    }
                }.frame(height: 12)
                Text("\(dutyPassDate(window.start)) — \(dutyPassDate(window.end))" + (overlap ? " · 重叠" : ""))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("点按回看最高点")
        .accessibilityIdentifier("duty.pass.bar")
    }
}
