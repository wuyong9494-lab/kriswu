import SwiftUI

struct DutyImagingScope {
    var points: [DutyGlobe.Station]
    var region: DutyImagingRegion?
    var reference: DutyGlobe.Station? { region?.center ?? points.first }
    var title: String {
        if let region { return String(format: "区域 · %.3f km²", region.area) }
        return points.count > 1 ? "\(points.count) 个目标点" : reference?.name ?? "选择成像点"
    }
}

@MainActor
struct DutyImagingView: View {
    let data: DutyGlobe.Dataset
    let source: String
    let replay: (String, DutyGlobe.Station, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scope: DutyImagingScope
    @State private var fleet: Set<String>
    @State private var start: Date
    @State private var end: Date
    @State private var days = 1
    @State private var roll = 35.0
    @State private var sun = 0.0
    @State private var testSun = false
    @State private var cone: String = ""
    @State private var editor = false
    @State private var choosing = false
    @State private var report: DutyImaging.Report?
    @State private var error: String?
    @State private var request: UUID?
    @FocusState private var editing: Bool

    init(data: DutyGlobe.Dataset, selected: Set<String>, target: DutyGlobe.Station?, time: Date,
         source: String, replay: @escaping (String, DutyGlobe.Station, Date) -> Void) {
        self.data = data
        self.source = source
        self.replay = replay
        let tracks = data.tracks.filter { selected.contains($0.id) }
        _fleet = State(initialValue: Set(tracks.map(\.id)))
        _start = State(initialValue: time)
        _end = State(initialValue: time.addingTimeInterval(86_400))

        // Demo uses a fixed sample site so both left and right looks can be
        // inspected. Never substitute a sample site for a real track or pick.
        let demoSite = tracks.first?.simulation != nil ? data.stations.first : nil
        let initial: DutyGlobe.Station? = target ?? demoSite ?? tracks.lazy.compactMap { track in
            track.position(at: time).map { position in
                DutyGlobe.Station(name: "起始星下点 · " + track.name,
                                  point: .init(latitude: position.latitude, longitude: position.longitude))
            }
        }.first
        _scope = State(initialValue: DutyImagingScope(points: initial.map { [$0] } ?? []))
    }

    private var span: ClosedRange<Date>? {
        let last = days == 0 ? end : start.addingTimeInterval(Double(days) * 86_400)
        guard last > start, last.timeIntervalSince(start) <= 604_800 else { return nil }
        return start...last
    }

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    DutyImagingResults(report: report, tracks: data.tracks, source: source) { id, site, instant in
                        replay(id, site, instant)
                        dismiss()
                    }
                } else {
                    settings
                }
            }
            .navigationTitle(report == nil ? "成像分析" : "成像机会")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { request = nil; dismiss() }
                        .accessibilityIdentifier("duty.imaging.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if report != nil {
                        Button("改条件") { report = nil }
                            .accessibilityIdentifier("duty.imaging.edit")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if editing { Spacer(); Button("收起键盘") { editing = false } }
                }
            }
        }
        .privacySensitive()
        .sheet(isPresented: $editor) {
            DutyImagingTargets(initial: scope, stations: data.stations) { updated in
                scope = updated
                cone = ""
            }
        }
        .sheet(isPresented: $choosing) { DutyImagingFleet(tracks: data.tracks, selection: $fleet) }
        .task(id: request) { if let id = request { await calculate(id) } }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                location
                VStack(alignment: .leading, spacing: 12) {
                    Button { choosing = true } label: {
                        HStack {
                            Text("🛰️  参与卫星").foregroundStyle(.primary)
                            Spacer()
                            Text("\(fleet.count) / \(data.tracks.count) 颗").monospacedDigit()
                            Image(systemName: "chevron.right").font(.footnote)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("duty.imaging.satellites")
                    Divider()
                    Picker("分析时段", selection: $days) {
                        Text("24 小时").tag(1)
                        Text("3 天").tag(3)
                        Text("7 天").tag(7)
                        Text("自定义").tag(0)
                    }.pickerStyle(.segmented)
                    DatePicker("开始", selection: $start)
                    if days == 0 { DatePicker("结束", selection: $end) }
                    Text("本机时间 · " + TimeZone.current.identifier)
                        .font(.caption).foregroundStyle(.secondary)
                    if let available = data.interval {
                        Text("星历范围  \(imagingDate(available.lowerBound)) – \(imagingDate(available.upperBound))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Button("使用星历时段") {
                            days = 0
                            start = available.lowerBound
                            end = min(start.addingTimeInterval(604_800), available.upperBound)
                        }.font(.callout.weight(.medium)).frame(minHeight: 44)
                    }
                }.card()
                limits
                Text("仅作本机几何估算。每次可见过境取离轴角最小的时刻，再检查侧摆和光照。未计入姿态机动、载荷、地形和实际任务约束。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: DS.readableWidth)
            .padding()
            .frame(maxWidth: .infinity)
            .disabled(request != nil)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                Button {
                    editing = false
                    error = nil
                    request = request == nil ? UUID() : nil
                } label: {
                    HStack {
                        if request != nil { ProgressView().tint(.white) }
                        Text(request == nil ? "计算成像机会" : "计算中 · 点此取消")
                    }
                }
                .buttonStyle(.primaryWide)
                .accessibilityIdentifier("duty.imaging.solve")
            }
            .frame(maxWidth: DS.readableWidth)
            .padding(.horizontal).padding(.vertical, 9)
            .frame(maxWidth: .infinity).background(.regularMaterial)
        }
    }

    private var location: some View {
        Button { editor = true } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("成像目标", systemImage: "scope")
                    Spacer(minLength: 8)
                    Text(source).multilineTextAlignment(.trailing).foregroundStyle(.cyan)
                }.font(.callout.weight(.medium))
                Text(scope.title).font(.title2.bold()).multilineTextAlignment(.leading)
                if let site = scope.reference {
                    Text(site.point.orbitLabel + String(format: " · %.0f m", site.point.altitude * 1000))
                        .font(.subheadline.monospacedDigit())
                }
                HStack {
                    Text("选点、绘制区域或导入").font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote)
                }.foregroundStyle(Color(red: 0.72, green: 0.89, blue: 1))
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(LinearGradient(colors: [Color(red: 0.05,green: 0.12,blue: 0.23),
                                                 Color(red: 0.07, green: 0.26, blue: 0.40)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }.buttonStyle(.plain).accessibilityIdentifier("duty.imaging.target")
    }

    private var limits: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("最大侧摆角", value: String(format: "±%.0f°", roll)).font(.headline)
            Slider(value: $roll, in: 0...90, step: 1).accessibilityLabel("最大侧摆角")
            Toggle("筛选太阳高度", isOn: $testSun)
            if testSun {
                LabeledContent("太阳高度至少", value: String(format: "%.0f°", sun))
                Slider(value: $sun, in: -18...90, step: 1).accessibilityLabel("最低太阳高度角")
            }
            if scope.region != nil {
                Divider()
                Text("假设圆形视场半角（度）").font(.callout.weight(.medium))
                TextField("可选 · 0.01 至 30", text: $cone)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($editing)
                Text("留空仅计算区域参考点。给出半角后估算指向该点时的单帧覆盖，不能代替推扫幅宽。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.card()
    }

    private func calculate(_ id: UUID) async {
        defer { if id == request { request = nil } }
        guard let span else { error = "结束时间须晚于开始时间，最长 7 天。"; return }
        guard !fleet.isEmpty else { error = "请选择卫星。"; return }
        guard scope.reference != nil else { error = "请先选择一个地面目标。"; return }
        let aperture = cone.trimmingCharacters(in: .whitespacesAndNewlines)
        let angle = Double(aperture.replacingOccurrences(of: ",", with: "."))
        guard aperture.isEmpty || (angle.map { (0.01...30).contains($0) } == true) else {
            error = "视场半角应在 0.01° 至 30° 之间。"; return
        }
        let tracks = data.tracks.filter { fleet.contains($0.id) }
        let targets = scope.points, region = scope.region, limit = roll, elevation = testSun ? sun : -90
        let task = Task.detached(priority: .userInitiated) {
            try DutyImaging.solve(tracks: tracks, targets: targets, interval: span, maxRoll: limit,
                                  minSun: elevation, region: region, cone: angle)
        }
        do {
            let value = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard !Task.isCancelled, request == id else { return }
            report = value
        } catch {
            if !Task.isCancelled && request == id { self.error = error.localizedDescription }
        }
    }
}

func imagingDate(_ date: Date) -> String {
    date.formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute().second())
}

private struct DutyImagingFleet: View {
    let tracks: [DutyGlobe.Track]
    @Binding var selection: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""

    var body: some View {
        NavigationStack {
            List {
                Button("全选") { selection = Set(tracks.map(\.id)) }
                Button("清除选择") { selection = [] }
                ForEach(tracks.filter { term.isEmpty || $0.name.localizedStandardContains(term) }) { track in
                    Button {
                        if !selection.insert(track.id).inserted { selection.remove(track.id) }
                    } label: {
                        Label(track.name, systemImage: selection.contains(track.id) ? "checkmark.circle.fill" : "circle")
                            .frame(minHeight: 44)
                    }
                }
            }
            .searchable(text: $term, prompt: "卫星名称或编号")
            .navigationTitle("本次计算 · \(selection.count) 颗")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
