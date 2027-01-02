import SwiftUI

struct DutyImagingScope {
    var points: [DutyGlobe.Station]
    var region: DutyImagingRegion?
    var elevation: DutyImagingElevation?
    var route: DutyImagingRoute?
    var reference: DutyGlobe.Station? {
        if let region { return region.center }
        guard let site = points.first, let elevation else { return points.first }
        return try? elevation.applying(to: [site]).first
    }
    var title: String {
        if let route { return String(format:"线路 · %.2f km · %d 点",route.kilometres,route.targets.count) }
        if let km = region?.circleRadiusKM { return String(format:"圆形 · 半径 %.3f km",km) }
        if let region { return String(format: "区域 · %.3f km²", region.ellipsoidAreaKM2) }
        return points.count > 1 ? "\(points.count) 个目标点" : reference?.name ?? "选择成像点"
    }
}

@MainActor
struct DutyImagingView: View {
    let data: DutyGlobe.Dataset
    let source: String
    let replay: (String, DutyGlobe.Station, Date, DutyOrbitReplay) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @State private var studies = false
    @State private var restoredSpan: ClosedRange<Date>?
    @State private var scope: DutyImagingScope
    @State private var fleet: Set<String>
    @State private var start: Date
    @State private var end: Date
    @State private var days = 1
    @State private var useUTC = false
    @State private var utcStart = ""
    @State private var utcEnd = ""
    @State private var roll = 35.0
    @State private var sun = 0.0
    @State private var testSun = false
    @State private var right = 35.0
    @State private var linked = true
    @State private var pitch = 90.0
    @State private var duration = ""
    @State private var settle = ""
    @State private var ceiling = ""
    @State private var shared: DutyImaging.Sensor?
    @State private var sensors: [String: DutyImaging.Sensor] = [:]
    @State private var attitude: DutyImagingAttitude?
    @Environment(\.dynamicTypeSize) private var fontSize
    @State private var configuring = false
    @State private var editor = false
    @State private var choosing = false
    @State private var report: DutyImaging.Report?
    @State private var error: String?
    @State private var request: UUID?
    @FocusState private var editing: Bool

    init(data: DutyGlobe.Dataset, selected: Set<String>, target: DutyGlobe.Station?, time: Date,
         source: String, initialRegion: DutyImagingRegion? = nil,
         initialElevation: DutyImagingElevation? = nil,
         replay: @escaping (String, DutyGlobe.Station, Date, DutyOrbitReplay) -> Void) {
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
        _scope = State(initialValue: DutyImagingScope(points: initialRegion == nil ? initial.map { [$0] } ?? [] : [],
                                                       region: initialRegion, elevation: initialRegion == nil ? initialElevation : nil))
    }

    private var span: ClosedRange<Date>? {
        if days == 0 && useUTC {
            return DutyImagingDates.resolve(utcStart,utcEnd,original:restoredSpan)
        }
        let last = days == 0 ? end : start.addingTimeInterval(Double(days) * 86_400)
        guard last > start, last.timeIntervalSince(start) <= 604_800 else { return nil }
        return start...last
    }

    private var libraryOwner: String? {
        guard !account.isExternalRestricted, !source.contains("模拟"), !source.contains("示例"),
              !source.contains("演示"), !data.tracks.contains(where:{ $0.simulation != nil }) else { return nil }
        return DutyPlannerDrafts.scope(store)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    DutyImagingResults(report: report, tracks: data.tracks, source: source) { id, site, instant, passage in
                        replay(id, site, instant, passage)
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
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if libraryOwner != nil {
                        Button { editing = false; studies = true } label: {
                            Label("分析记录",systemImage:"clock.arrow.circlepath")
                        }.disabled(request != nil).accessibilityIdentifier("duty.study.open")
                    }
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
        .sheet(isPresented:$studies) {
            if let owner = libraryOwner {
                DutyStudyView(owner:owner,tracks:data.tracks,scope:scope,attitude:attitude,shared:shared,
                              sensors:sensors,report:report,restore:restore)
                    .id(owner)
            } else { Text("当前身份无法查看记录。").onAppear { studies = false } }
        }
        .sheet(isPresented: $editor) {
            DutyImagingTargets(initial: scope, stations: data.stations) { updated in
                scope = updated
            }
        }
        .sheet(isPresented: $choosing) { DutyImagingFleet(tracks: data.tracks, selection: $fleet) }
        .sheet(isPresented: $configuring) {
            DutyImagingSensorEditor(tracks: data.tracks.filter { fleet.contains($0.id) },
                                    shared: $shared, sensors: $sensors, attitude:$attitude,
                                    canVerify:!source.contains("模拟") && !source.contains("示例"))
        }
        .task(id: request) { if let id = request { await calculate(id) } }
    }

    private var settings: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 730 && fontSize < .xxLarge
            let layout = wide ? AnyLayout(HStackLayout(alignment:.top,spacing:16))
                              : AnyLayout(VStackLayout(alignment:.leading,spacing:16))
            ScrollView {
                layout {
                    VStack(alignment:.leading,spacing:14) {
                        location
                        selection
                    }.frame(maxWidth:.infinity)
                    VStack(alignment:.leading,spacing:14) {
                        limits
                        sensorCard
                        Text("侧摆和俯仰为分析上限。实际成像还需核验载荷、光轴和地形。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity)
                }
                .frame(maxWidth:wide ? 1100 : DS.readableWidth)
                .padding()
                .frame(maxWidth:.infinity)
                .disabled(request != nil)
            }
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

    private var selection: some View {
        VStack(alignment:.leading,spacing:10) {
            Button { choosing = true } label: {
                HStack {
                    Text("🛰️  参与卫星").foregroundStyle(.primary)
                    Spacer()
                    Text("\(fleet.count) / \(data.tracks.count) 颗").monospacedDigit()
                    Image(systemName:"chevron.right").font(.footnote)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("duty.imaging.satellites")
            Divider()
            timeSettings
        }.card()
    }

    private func setUTC(_ value: Bool) {
        if value {
            restoredSpan = start < end ? start...end : nil
            utcStart = DutySTK.stamp(start)
            utcEnd = DutySTK.stamp(end)
        } else if useUTC {
            guard let exact = DutyImagingDates.resolve(utcStart,utcEnd,original:restoredSpan) else {
                error = "请先修正 UTC 时段，最长 7 天。"
                return
            }
            start = exact.lowerBound
            end = exact.upperBound
        }
        error = nil
        useUTC = value
    }

    private var quickDays: Binding<Int> {
        Binding(get:{ days },set:{ value in
            guard days != value else { return }
            if days == 0 && useUTC {
                setUTC(false)
                guard !useUTC else { return }
            }
            if value == 0 { end = start.addingTimeInterval(Double(days) * 86_400) }
            days = value
        })
    }

    @ViewBuilder private var timeSettings: some View {
        Picker("分析时段", selection: quickDays) {
            Text("24 小时").tag(1)
            Text("3 天").tag(3)
            Text("7 天").tag(7)
            Text("自定义").tag(0)
        }.pickerStyle(.segmented)
        if days == 0 {
            Toggle("精确输入 UTC", isOn:Binding(get:{ useUTC },set:setUTC)).font(.subheadline)
        }
        if days == 0 && useUTC {
            utcField("开始 UTC", $utcStart)
            utcField("结束 UTC", $utcEnd)
            Text("ISO 8601 或 STK UTCG，支持小数秒。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            DatePicker("开始", selection: $start)
            if days == 0 { DatePicker("结束", selection: $end) }
            Text("本机时间 · " + TimeZone.current.identifier)
                .font(.caption).foregroundStyle(.secondary)
        }
        if let available = DutyImagingDates.bounds(data.tracks,selected:fleet) {
            let bounds = days == 0 && useUTC
                ? DutySTK.stamp(available.lowerBound) + " – " + DutySTK.stamp(available.upperBound)
                : imagingDate(available.lowerBound) + " – " + imagingDate(available.upperBound)
            Text("所选卫星星历总范围  " + bounds).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Button("使用星历时段") {
                days = 0
                start = available.lowerBound
                end = min(start.addingTimeInterval(604_800), available.upperBound)
                restoredSpan = start...end
                error = nil
                utcStart = DutySTK.stamp(start)
                utcEnd = DutySTK.stamp(end)
            }.font(.callout.weight(.medium)).frame(minHeight: 44)
        }
    }

    private func utcField(_ title: String, _ field: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: field).font(.callout.monospacedDigit())
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder).focused($editing)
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
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:8) {
                        Text(scope.title).font(.title2.bold()).multilineTextAlignment(.leading)
                        if let site = scope.reference {
                            Text(site.point.orbitLabel + String(format: " · %.2f m", site.point.altitude * 1000))
                                .font(.caption.monospacedDigit()).multilineTextAlignment(.leading)
                        }
                    }
                    if let point = scope.reference?.point, scope.region == nil, fontSize < .xxLarge {
                        Spacer(minLength:0)
                        ImagingPinCompass(point:point).frame(width:86,height:86)
                    }
                }
                if scope.elevation != nil {
                    Label("本地高程网格 · 双线性插值", systemImage: "mountain.2")
                        .font(.caption.weight(.medium))
                }
                if let region = scope.region {
                    ImagingTargetPlot(region: region)
                }
                HStack {
                    Text("选点、画线、绘制区域或导入").font(.subheadline.weight(.medium))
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("窗口条件", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Button(linked ? "分别设定左右" : "恢复对称") {
                    if linked { right = roll }
                    linked.toggle()
                }.font(.subheadline).frame(minHeight: 44)
            }
            if linked {
                HStack(spacing:8) {
                    ForEach([10,15,30,45],id:\.self) { limit in
                        Button {
                            roll = Double(limit)
                        } label: {
                            Text("\(limit)°")
                                .font(.callout.weight(.medium))
                                .frame(maxWidth:.infinity,minHeight:44)
                                .background(Color.accentColor.opacity(roll == Double(limit) ? 0.18 : 0.06),
                                            in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain).accessibilityLabel("左右侧摆上限 \(limit) 度")
                    }
                }
            }
            ImagingAngleInput(title: linked ? "左右侧摆上限" : "左摆上限", value: $roll)
            if !linked { ImagingAngleInput(title: "右摆上限", value: $right) }
            ImagingAngleInput(title: "前后俯仰上限", value: $pitch)
            Toggle("筛选太阳高度", isOn: $testSun)
            if testSun { ImagingAngleInput(title: "最低太阳高度角", value: $sun, lower: -18) }
            Divider()
            DisclosureGroup("时长与地面采样距离") {
                VStack(alignment: .leading, spacing: 9) {
                    limitField("最短窗口（秒）", $duration)
                    limitField("稳定时间（秒）", $settle)
                    limitField("最大 GSD（米）", $ceiling)
                    Text("稳定时间从窗口起点扣除。限制 GSD 时缺少焦距或探元尺寸的卫星不会入选。")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(.top, 8)
            }.font(.subheadline.weight(.medium))
        }.card()
    }

    private func limitField(_ name: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(name)
            Spacer()
            TextField("不限", text: value).keyboardType(.decimalPad).focused($editing)
                .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
                .frame(maxWidth: 110).accessibilityLabel(name)
        }
    }

    private var sensorCard: some View {
        let count = fleet.filter { sensors[$0] != nil }.count
        return Button { editing = false; configuring = true } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("载荷与指向", systemImage: "camera.aperture").font(.headline)
                        .foregroundStyle(DS.Palette.textPrimary)
                    Spacer()
                    Text(shared == nil && count == 0 ? "未配置" : "编辑")
                    Image(systemName: "chevron.right").font(.footnote)
                }
                if count == 0 && shared == nil {
                    Text(scope.region == nil ? "可选填视场、推扫时间、焦距、安装偏角等。" : "暂按区域参考点计算。填写视场半角后可估算面覆盖。")
                } else {
                    Text("通用参数\(shared == nil ? "未设置" : "已设置") · \(count) 颗单独设置")
                }
                if let attitude {
                    Label("已导入 \(attitude.count) 条光轴数据",systemImage:"scope")
                }
            }.font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading).card()
        }.buttonStyle(.plain).accessibilityIdentifier("duty.imaging.sensors")
    }

    private func restore(_ study:DutyStudy,_ recipe:DutyStudy.Recipe) {
        guard libraryOwner != nil, request == nil else { return }
        let l = study.limits
        scope = .init(points:recipe.points,region:recipe.region,
                      elevation:study.terrain == nil ? nil : scope.elevation,route:recipe.route)
        if study.attitude == nil { attitude = nil }
        fleet = recipe.names
        sensors = recipe.profiles
        shared = study.shared
        start = study.start
        end = study.end
        restoredSpan = start...end
        days = 0
        useUTC = true
        utcStart = DutySTK.stamp(start)
        utcEnd = DutySTK.stamp(end)
        roll = l.left
        right = l.right
        linked = l.right == l.left
        pitch = l.pitch
        testSun = l.sun > -90
        sun = testSun ? l.sun : 0
        duration = l.duration > 0 ? String(l.duration) : ""
        settle = l.settle > 0 ? String(l.settle) : ""
        ceiling = l.maxGSD.map { String($0) } ?? ""
        error = nil
        report = nil
    }

    private func calculate(_ id: UUID) async {
        defer { if id == request { request = nil } }
        guard let span else { error = "请检查时间格式，结束须晚于开始，最长 7 天。"; return }
        guard !fleet.isEmpty else { error = "请选择卫星。"; return }
        guard scope.reference != nil else { error = "请先选择一个地面目标。"; return }
        var criteria = DutyImaging.Limits(left: roll, right: linked ? roll : right, pitch: pitch,
                                          sun: testSun ? sun : -90)
        do {
            criteria.duration = try imagingNumber(duration) ?? 0
            criteria.settle = try imagingNumber(settle) ?? 0
            criteria.maxGSD = try imagingNumber(ceiling)
            try criteria.validate()
        } catch { self.error = error.localizedDescription; return }
        let tracks = data.tracks.filter { fleet.contains($0.id) }
        if let available = DutyImagingDates.bounds(tracks,selected:fleet),
           (span.upperBound <= available.lowerBound || span.lowerBound >= available.upperBound),
           !tracks.contains(where:{ $0.simulation != nil }) {
            error = "分析时间不在所选星历范围内，请点「使用星历时段」。"
            return
        }
        let targets = scope.points, region = scope.region, limits = criteria, grid = scope.elevation
        let sharedSensor = shared, profiles = sensors, route = scope.route, axis = attitude
        let task = Task.detached(priority: .userInitiated) {
            try DutyImaging.solve(tracks: tracks, targets: targets, interval: span, limits: limits,
                                  region:region, sharedSensor:sharedSensor, sensors:profiles,
                                  elevation:grid,route:route,attitude:axis)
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
