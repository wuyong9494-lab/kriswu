import SwiftUI

enum DutyOrbitTool: String, Identifiable {
    case forward, reverse, samples, paste, elements, jilin, tle, places, weather, sky, fleet, imaging, precision
    var id: String { rawValue }
    var title: String {
        switch self {
        case .forward: return "卫星查点"
        case .reverse: return "点位查星"
        case .samples: return "星下点轨迹"
        case .paste: return "粘贴星历"
        case .elements: return "手输六根数"
        case .jilin: return "吉林一号"
        case .tle: return "导入轨道根数"
        case .fleet: return "卫星与轨道"
        case .imaging: return "成像分析"
        case .precision: return "精度中心"
        case .sky: return "天空视图"
        case .places: return "查地点"
        case .weather: return "点位云量"
        }
    }
}

struct DutyOrbitResult {
    let mode: DutyOrbitTool
    let query: String
    let minimum: Double
    let report: DutyGlobeAccess.Report
    // Retain exactly what was calculated for “改条件”, never a later map selection.
    struct Criteria {
        let name, station, lat, lon, height: String
        let subset: Set<String>
        let batch: Bool
        let start, end: Date
        let target: DutyGlobe.Station?
    }
    let criteria: Criteria
}

extension DutyGlobe.Point {
    var orbitLabel: String {
        String(format: "%.5f°%@  %.5f°%@", abs(latitude), latitude < 0 ? "S" : "N",
               abs(longitude), longitude < 0 ? "W" : "E")
    }
}

private func orbitDate(_ value: Date) -> String {
    value.formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute().second())
}

@MainActor
struct DutyGlobeSearch: View {
    let mode: DutyOrbitTool
    let data: DutyGlobe.Dataset
    let source: String
    let target: DutyGlobe.Station?
    let replay: (DutyGlobeAccess.Window, Date, Double) -> Void
    @Binding var last: DutyOrbitResult?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var name: String
    @State private var stationName = ""
    @State private var batch = false
    @State private var lat: String
    @State private var lon: String
    @State private var height: String
    @State private var subset: Set<String>
    @State private var start: Date
    @State private var end: Date
    @State private var threshold: Double
    @State private var request: UUID?
    @State private var failure: String?
    @State private var showReport: Bool
    @FocusState private var editing: Bool

    init(mode: DutyOrbitTool, data: DutyGlobe.Dataset, source: String, selected: String, time: Date,
         target: DutyGlobe.Station?, minimum: Double, analysis: Set<String>? = nil, last: Binding<DutyOrbitResult?>, resume: Bool,
         replay: @escaping (DutyGlobeAccess.Window, Date, Double) -> Void) {
        self.mode = mode
        self.data = data
        self.source = source
        let previous = resume && last.wrappedValue?.mode == mode ? last.wrappedValue : nil
        let saved = previous?.criteria
        self.target = saved == nil ? target : saved?.target
        self.replay = replay
        _last = last
        _subset = State(initialValue: saved?.subset ?? analysis ?? Set(data.tracks.map(\.name)))
        _batch = State(initialValue: saved?.batch ?? false)
        _stationName = State(initialValue: saved?.station ?? "")
        _showReport = State(initialValue: previous != nil)
        let active = data.tracks.contains { $0.id == selected } ? selected : data.tracks.first?.id ?? ""
        _name = State(initialValue: saved?.name ?? active)
        let first = data.interval?.lowerBound ?? time
        let lastDate = min(first.addingTimeInterval(86400 * 7), data.interval?.upperBound ?? first.addingTimeInterval(86400))
        _start = State(initialValue: saved?.start ?? first)
        _end = State(initialValue: saved?.end ?? lastDate)
        _threshold = State(initialValue: previous?.minimum ?? minimum)
        _lat = State(initialValue: saved?.lat ?? target.map { String($0.point.latitude) } ?? "")
        _lon = State(initialValue: saved?.lon ?? target.map { String($0.point.longitude) } ?? "")
        _height = State(initialValue: saved?.height ?? target.map { String($0.point.altitude * 1000) } ?? "0")
    }

    private var stations: [DutyGlobe.Station] {
        guard let target, !data.stations.contains(where: { $0.name == target.name }) else { return data.stations }
        return [target] + data.stations
    }

    var body: some View {
        NavigationStack {
            Group {
                if showReport, let last {
                    DutyOrbitResults(result: last, replay: { window, time in
                        replay(window, time, last.minimum)
                        dismiss()
                    })
                } else { form }
            }
            .navigationTitle(showReport ? "过境窗口" : mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showReport {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("改条件") { showReport = false }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("收起") { editing = false } }
            }
            .task(id: request) { if let id = request { await calculate(id) } }
            .alert("暂时无法计算", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("知道了") { failure = nil }
            } message: { Text(failure ?? "") }
        }
        .privacySensitive()
    }

    private var form: some View {
        Form {
            Section {
                Label(source + " · " + String(data.tracks.count) + " 颗卫星", systemImage: "globe.asia.australia.fill")
                    .font(.subheadline.weight(.medium))
                if mode == .forward {
                    if data.tracks.count > 1 {
                        Toggle("多星联合查询", isOn: $batch).accessibilityIdentifier("duty.orbit.batch")
                    }
                    if !batch {
                        Picker("卫星", selection: $name) {
                            ForEach(data.tracks) { Text($0.name).tag($0.id) }
                        }
                    }
                    if !stations.isEmpty {
                        Picker("过境点位", selection: $stationName) {
                            Text("全部（\(stations.count)）").tag("")
                            ForEach(stations) { Text($0.name).tag($0.name) }
                        }
                    }
                }
                if mode == .reverse || batch {
                    DisclosureGroup(subset.count == data.tracks.count ? "全部卫星" : "已选 \(subset.count) 颗") {
                        Button("全选") { subset = Set(data.tracks.map(\.name)) }
                        Button("只选当前卫星") { subset = [name] }
                        ForEach(data.tracks) { track in
                            Button {
                                if !subset.insert(track.name).inserted { subset.remove(track.name) }
                            } label: {
                                Label(track.name, systemImage: subset.contains(track.name) ? "checkmark.circle.fill" : "circle")
                                    .frame(minHeight: 40)
                            }
                        }
                    }
                }
            }
            if mode == .reverse || stations.isEmpty { pointFields }
            Section {
                DatePicker("开始", selection: $start)
                DatePicker("结束", selection: $end)
                if let span = data.interval {
                    Button("使用星历时段（最长 7 天）") {
                        start = span.lowerBound
                        end = min(span.upperBound, start.addingTimeInterval(604800))
                    }
                }
                Stepper("最低仰角  \(Int(threshold))°", value: $threshold, in: 0...89, step: 1)
            } header: {
                Text("本机时间 · " + TimeZone.current.identifier)
            } footer: {
                Text("按 WGS84 计算几何可见时段。只使用当前星历，不外推。可见性不代表可成像或已安排任务。")
            }
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
        .disabled(request != nil)
        .safeAreaInset(edge: .bottom) {
            Button {
                editing = false
                request = request == nil ? UUID() : nil
            } label: {
                HStack {
                    if request != nil { ProgressView().tint(.white) }
                    Text(request != nil ? "计算中 · 点此取消" : "计算过境")
                }.font(.headline).frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("duty.orbit.calculate")
            .padding(.horizontal).padding(.vertical, 8).background(.ultraThinMaterial)
        }
    }

    private var pointFields: some View {
        Section {
            if !stations.isEmpty {
                Menu {
                    ForEach(stations) { site in
                        Button(site.name) { fill(site.point, heightKM: site.point.altitude) }
                    }
                } label: { Label("从站点选择", systemImage: "mappin.and.ellipse") }
            }
            if let point = data.tracks.first(where: { $0.name == name })?.position(at: start) {
                Button("使用起点星下点 · " + name) { fill(point, heightKM: 0) }
                    .accessibilityIdentifier("duty.orbit.nadir")
            }
            field("纬度", "南纬为负", $lat, "latitude")
            field("经度", "西经为负", $lon, "longitude")
            field("椭球高（米）", "−500 至 10000", $height, "height")
        } header: { Text("地面点 · WGS84") }
    }

    private func field(_ label: String, _ hint: String, _ value: Binding<String>, _ id: String) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text(label).layoutPriority(1)
            TextField(hint, text: value)
                .multilineTextAlignment(size.isAccessibilitySize ? .leading : .trailing)
                .keyboardType(.numbersAndPunctuation).focused($editing)
                .accessibilityLabel(label).accessibilityIdentifier("duty.orbit." + id)
        }
    }

    private func fill(_ point: DutyGlobe.Point, heightKM: Double) {
        lat = String(point.latitude)
        lon = String(point.longitude)
        height = String(heightKM * 1000)
        editing = false
    }

    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "，", with: ".").replacingOccurrences(of: ",", with: "."))
    }

    private func calculate(_ id: UUID) async {
        defer { if id == request { request = nil } }
        guard start < end, end.timeIntervalSince(start) <= 604800 else {
            failure = "结束须晚于开始，单次查询最长 7 天。"
            return
        }
        let sites: [DutyGlobe.Station]
        if mode == .reverse || stations.isEmpty {
            guard let latitude = number(lat), (-90...90).contains(latitude),
                  let longitude = number(lon), (-180...180).contains(longitude),
                  let meters = number(height), (-500...10000).contains(meters) else {
                failure = "请核对纬度（±90°）、经度（±180°）和椭球高（−500 至 10000 米）。"
                return
            }
            let point = DutyGlobe.Point(latitude: latitude, longitude: longitude, altitude: meters / 1000)
            sites = [stations.first(where: { $0.point.latitude == latitude && $0.point.longitude == longitude &&
                abs($0.point.altitude - point.altitude) < 1e-9 }) ?? .init(name: "选定点 · " + point.orbitLabel, point: point)]
        } else {
            sites = stations.filter { stationName.isEmpty || $0.name == stationName }
        }
        let tracks = data.tracks.filter { mode == .forward && !batch ? $0.name == name : subset.contains($0.name) }
        guard !tracks.isEmpty else { failure = "请至少选择一颗卫星。"; return }
        guard tracks.count * sites.count <= 2048 else {
            failure = "查询组合超过 2048 组，请减少卫星或点位数量后分批查询。"
            return
        }
        let span = start...end
        let criteria = DutyOrbitResult.Criteria(name: name, station: stationName, lat: lat, lon: lon, height: height,
                                                subset: subset, batch: batch, start: start, end: end, target: target)
        let angle = threshold
        let worker = Task.detached(priority: .userInitiated) {
            try DutyGlobeAccess.solve(tracks: tracks, stations: sites, interval: span, minimum: angle)
        }
        do {
            let report = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, id == request else { return }
            let name = tracks.count == 1 ? tracks[0].name : "\(tracks.count) 颗卫星"
            let scope = mode == .forward ? "\(name) · \(sites.count) 个点位" : "\(sites[0].point.orbitLabel) · \(tracks.count) 颗"
            let title = "\(source)　\(scope)\n\(orbitDate(start)) – \(orbitDate(end))"
            last = .init(mode: mode, query: title, minimum: angle, report: report, criteria: criteria)
            showReport = true
        } catch {
            if !Task.isCancelled, id == request { failure = error.localizedDescription }
        }
    }
}

private struct DutyOrbitResults: View {
    let result: DutyOrbitResult
    let replay: (DutyGlobeAccess.Window, Date) -> Void
    @State private var sort = 0
    @State private var forecast: DutyGlobe.Station?
    @Environment(\.dynamicTypeSize) private var size
    private var sorted: [DutyGlobeAccess.Window] {
        result.report.windows.sorted {
            if sort == 1, $0.elevation != $1.elevation { return $0.elevation > $1.elevation }
            if sort == 2, $0.rangeKM != $1.rangeKM { return $0.rangeKM < $1.rangeKM }
            return $0.start < $1.start
        }
    }

    var body: some View {
        List {
            Section {
                Text(result.query).font(.subheadline.monospacedDigit())
                Label("\(result.report.windows.count) 个窗口 · 仰角 ≥ \(Int(result.minimum))°", systemImage: "clock")
                    .font(.headline).accessibilityIdentifier("duty.orbit.count")
                if !result.report.unavailable.isEmpty {
                    Text("未计算（无连续星历）：" + result.report.unavailable.joined(separator: "、")).foregroundStyle(DS.Palette.warning)
                }
                if !result.report.partial.isEmpty {
                    Text("仅部分时段有星历：" + result.report.partial.joined(separator: "、")).foregroundStyle(DS.Palette.warning)
                }
                if result.report.windows.isEmpty {
                    Text("在可计算的时段内没有符合条件的窗口。可调整起止时间或降低最低仰角。")
                } else {
                    Picker("排序", selection: $sort) {
                        Text("最早进入").tag(0)
                        Text("最高仰角").tag(1)
                        Text("峰值斜距").tag(2)
                    }.pickerStyle(.segmented)
                }
            } footer: { Text("本机时间。点时刻回看；星历或查询边界截断的窗口只计已知部分。") }
            ForEach(sorted) { w in
                VStack(alignment: .leading, spacing: 8) {
                    Text(result.mode == .forward ? w.track + " · " + w.station.name : w.track).font(.headline)
                    if !AppStore.isDemo {
                        Button { forecast = w.station } label: {
                            Label("比较此点各圈云量", systemImage: "cloud.sun")
                                .font(.subheadline).frame(minHeight: 44)
                        }.buttonStyle(.borderless)
                    }
                    Text(String(format: "最高 %.2f°　斜距 %.1f km　%.1f 秒", w.elevation, w.rangeKM, w.end.timeIntervalSince(w.start)))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        instant(w.clippedStart ? "起点截断" : "进入", w.start, w)
                        instant("最高点", w.peak, w)
                        instant(w.clippedEnd ? "终点截断" : "离开", w.end, w)
                    }
                }.padding(.vertical, 4)
            }
        }.appList()
        .sheet(item: $forecast) { site in
            DutyCloudCoverPanel(point: site.point, windows: result.report.windows.filter {
                $0.station.point.latitude == site.point.latitude && $0.station.point.longitude == site.point.longitude
                && $0.station.point.altitude == site.point.altitude
            })
        }
    }

    private func instant(_ title: String, _ date: Date, _ window: DutyGlobeAccess.Window) -> some View {
        Button { replay(window, date) } label: {
            VStack(spacing: 3) {
                Text(title).font(.caption)
                Text(date, format: .dateTime.month().day()).font(.caption2)
                Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.vertical, 4).background(DS.Palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.borderless)
        .accessibilityIdentifier(title == "最高点" ? "duty.orbit.peak" : "duty.orbit.edge")
    }
}
