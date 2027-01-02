import SwiftUI

enum DutyOrbitTool: String, Identifiable {
    case forward, reverse, samples, paste, elements, jilin, tle, places, weather, sky, fleet, imaging, precision
    var id: String { rawValue }
    var title: String {
        switch self {
        case .forward, .reverse: return "过境分析"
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
    let output: DutyPassAnalysis.Output
    var report: DutyGlobeAccess.Report { output.report }
    struct Replay {
        let track: String
        let station: DutyGlobe.Station
    }
    // Retain exactly what was calculated for “改条件”, never a later map selection.
    struct Criteria {
        let name, lat, lon, height: String
        let usePoint: Bool
        let sites: Set<String>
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

func dutyPassDate(_ value: Date) -> String {
    value.formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute().second())
}

@MainActor
struct DutyGlobeSearch: View {
    let mode: DutyOrbitTool
    let data: DutyGlobe.Dataset
    let source: String
    let target: DutyGlobe.Station?
    let replay: (DutyOrbitResult.Replay, Date, Double) -> Void
    @Binding var last: DutyOrbitResult?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var name: String
    @State private var siteNames: Set<String>
    @State private var usePoint: Bool
    @State private var pickTracks = false
    @State private var pickSites = false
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
         replay: @escaping (DutyOrbitResult.Replay, Date, Double) -> Void) {
        self.mode = mode
        self.data = data
        self.source = source
        let previous = resume && last.wrappedValue?.mode == mode ? last.wrappedValue : nil
        let saved = previous?.criteria
        let currentTarget = saved == nil ? target : saved?.target
        self.target = currentTarget
        self.replay = replay
        _last = last
        let trackNames = Set(data.tracks.map(\.name))
        let siteNames = Set(data.stations.map(\.name) + (currentTarget.map { [$0.name] } ?? []))
        _subset = State(initialValue: (saved?.subset ?? analysis ?? trackNames).intersection(trackNames))
        _batch = State(initialValue: saved?.batch ?? (mode == .reverse && data.tracks.count > 1))
        _siteNames = State(initialValue: saved?.sites ?? siteNames)
        _usePoint = State(initialValue: saved?.usePoint ?? (mode == .reverse || siteNames.isEmpty))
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
                if data.tracks.count > 1 {
                    Toggle("多星联合查询", isOn: $batch).accessibilityIdentifier("duty.orbit.batch")
                }
                if batch {
                    selection("卫星", selected: subset, all: data.tracks.count) { pickTracks = true }
                        .accessibilityIdentifier("duty.pass.satellites")
                } else {
                    Picker("卫星", selection: $name) {
                        ForEach(data.tracks) { Text($0.name).tag($0.id) }
                    }
                }
            } header: {
                Label(source + " · \(data.tracks.count) 颗", systemImage: "globe.asia.australia.fill")
            }
            Section {
                if !stations.isEmpty {
                    Picker("地面位置", selection: $usePoint) {
                        Text("地面站").tag(false)
                        Text("经纬度").tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("duty.pass.point")
                }
                if usePoint {
                    pointFields
                } else {
                    selection("站点", selected: siteNames, all: stations.count) { pickSites = true }
                        .accessibilityIdentifier("duty.pass.stations")
                }
            } header: { Text(usePoint ? "地面位置 · WGS84" : "地面位置") }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54))], spacing: 6) {
                    ForEach([0, 5, 10, 15, 30], id: \.self) { angle in
                        Button { threshold = Double(angle) } label: {
                            Text("\(angle)°").font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(DS.Palette.accent.opacity(threshold == Double(angle) ? 0.2 : 0.05),
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("最低仰角 \(angle) 度")
                        .accessibilityAddTraits(threshold == Double(angle) ? .isSelected : [])
                    }
                }
            } header: {
                Text("本机时间 · " + TimeZone.current.identifier)
            } footer: {
                Text("仅在星历有效时段计算几何可见性。未计地形、折射及设备限制，不能据此判定可成像或已安排任务。")
            }
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
        .disabled(request != nil)
        .sheet(isPresented: $pickTracks) {
            DutyPassChooser(title: "选择卫星", names: data.tracks.map(\.name), active: name, picked: $subset)
        }
        .sheet(isPresented: $pickSites) {
            DutyPassChooser(title: "选择站点", names: stations.map(\.name), active: nil, picked: $siteNames)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                editing = false
                request = request == nil ? UUID() : nil
            } label: {
                HStack {
                    if request != nil { ProgressView().tint(.white) }
                    Text(request != nil ? "计算中 · 点此取消" : "计算过境")
                    if request == nil && !size.isAccessibilitySize {
                        let count = (batch ? subset.count : 1) * (usePoint ? 1 : siteNames.count)
                        Text("· \(count) 组").monospacedDigit()
                    }
                }.font(.headline).frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("duty.orbit.calculate")
            .padding(.horizontal).padding(.vertical, 8).background(.ultraThinMaterial)
        }
    }

    private func selection(_ title: String, selected: Set<String>, all: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected.count == all { Text("全部\(title) · \(all)") }
                else if selected.count == 1 { Text(selected.first ?? "") }
                else { Text("已选 \(selected.count)") }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var pointFields: some View {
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
        if usePoint {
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
            sites = stations.filter { siteNames.contains($0.name) }
        }
        let tracks = data.tracks.filter { !batch ? $0.name == name : subset.contains($0.name) }
        guard !tracks.isEmpty else { failure = "请至少选择一颗卫星。"; return }
        guard !sites.isEmpty else { failure = "请至少选择一个地面站，或输入经纬度。"; return }
        guard tracks.count * sites.count <= 2048 else {
            failure = "查询组合超过 2048 组，请减少卫星或点位数量后分批查询。"
            return
        }
        let span = start...end
        let criteria = DutyOrbitResult.Criteria(name: name, lat: lat, lon: lon, height: height,
                                                usePoint: usePoint, sites: siteNames,
                                                subset: subset, batch: batch, start: start, end: end, target: target)
        let angle = threshold, origin = source
        let worker = Task.detached(priority: .userInitiated) {
            try DutyPassAnalysis.solve(tracks: tracks, sites: sites, interval: span, minimum: angle, source: origin)
        }
        do {
            let report = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, id == request else { return }
            let name = tracks.count == 1 ? tracks[0].name : "\(tracks.count) 颗卫星"
            let siteLabel = sites.count == 1 ? sites[0].name : "\(sites.count) 个点位"
            let scope = "\(name) · \(siteLabel)"
            let title = "\(source)　\(scope)\n\(dutyPassDate(start)) – \(dutyPassDate(end))"
            last = .init(mode: mode, query: title, minimum: angle, output: report, criteria: criteria)
            showReport = true
        } catch {
            if !Task.isCancelled, id == request { failure = error.localizedDescription }
        }
    }
}

private struct DutyPassChooser: View {
    let title: String
    let names: [String]
    let active: String?
    @Binding var picked: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""

    var body: some View {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = names.filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) }
        NavigationStack {
            List {
                Section {
                    Button(term.isEmpty ? "全选" : "选中搜索结果") { picked.formUnion(filtered) }
                    if let active { Button("只选当前卫星") { picked = [active] } }
                    Button(term.isEmpty ? "清空选择" : "取消选择搜索结果") { picked.subtract(filtered) }
                }
                Section("已选 \(picked.count) / \(names.count)") {
                    if filtered.isEmpty { Text("没有匹配项").foregroundStyle(.secondary) }
                    ForEach(filtered, id: \.self) { item in
                        Button {
                            if !picked.insert(item).inserted { picked.remove(item) }
                        } label: {
                            Label(item, systemImage: picked.contains(item) ? "checkmark.circle.fill" : "circle")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.accessibilityAddTraits(picked.contains(item) ? .isSelected : [])
                    }
                }
            }
            .appList().searchable(text: $filter, prompt: "搜索名称或编号")
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("duty.pass.done")
                }
            }
        }.privacySensitive()
    }
}
