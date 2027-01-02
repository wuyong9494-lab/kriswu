import SwiftUI
import UniformTypeIdentifiers

/// Keep this screen off the presenting tab's navigation bar. Its own stack
/// remains available for local drill-downs even while the globe fills the screen.
@MainActor
struct DutyGlobeLauncher<Content:View>: View {
    let reviewDate: Date?
    let startImaging: Bool
    let label: () -> Content
    @State private var showing = false

    init(reviewDate:Date? = nil,startImaging:Bool = false,@ViewBuilder label:@escaping () -> Content) {
        self.reviewDate = reviewDate
        self.startImaging = startImaging
        self.label = label
    }

    var body: some View {
        Button { showing = true } label: { label() }
            .fullScreenCover(isPresented:$showing) {
                NavigationStack {
                    DutyGlobeView(reviewDate:reviewDate,startImaging:startImaging) { showing = false }
                }
            }
    }
}

/// Duty-only entry point. Removing the view or changing identity discards imported data.
@MainActor
struct DutyGlobeView: View {
    let reviewDate: Date?
    let startImaging: Bool
    let onClose: () -> Void
    init(reviewDate: Date? = nil, startImaging: Bool = false, onClose:@escaping () -> Void) {
        self.reviewDate = reviewDate
        self.startImaging = startImaging
        self.onClose = onClose
    }
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if account.isExternalRestricted {
                VStack(spacing:20) {
                    Label("请使用值班账号查看", systemImage: "lock")
                    Button("返回",action:onClose)
                }
            } else {
                DutyGlobeExplorer(reviewDate: reviewDate, startImaging: startImaging,
                                  owner:DutyPlannerDrafts.scope(store),onClose:onClose)
                    .id("\(store.role.rawValue)-\(store.dutyAdminLoginID?.uuidString ?? "")-\(DutyPlannerDrafts.scope(store) ?? "")")
                    .privacySensitive()
                    .overlay { if phase == .background { DS.Palette.background.ignoresSafeArea() } }
            }
        }
        .appBackground()
        .toolbar(.hidden,for:.navigationBar)
        .hidesFloatingTabBar()
    }
}

@MainActor
private struct DutyGlobeExplorer: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var demo = false
    @State private var data = DutyGlobe.Dataset(tracks: [], stations: [])
    @State private var imported: DutyGlobe.Dataset?
    @State private var selected = ""
    @State private var clock = DutyGlobe.Clock(at: Date())
    @State private var displayTime = DutyGlobe.DisplayTime.beijing
    @State private var following = true
    @State private var minimum = 10.0
    @State private var cameraTarget: DutyGlobe.Point?
    @State private var cameraRevision = 0
    @State private var sceneRevision = 0
    @State private var playing = false
    @State private var reverse = false
    @State private var playBounds: ClosedRange<Date>?
    @State private var speed = 60
    @State private var catalogTitle = ""
    @State private var generatedBy: DutyOrbitTool?
    @State private var epochs: [String: Date] = [:]
    @StateObject private var sky = DutySatelliteWeather()
    @State private var expanded = false
    @State private var openImaging = false
    @State private var flat = false
    @State private var fleet: DutyOrbitSelection?
    @State private var trayOpen = false
    @State private var orientation: DutyPrecision.Table?
    @State private var nearby = [String]()
    @State private var showLayers = false
    @State private var layerAction: DutyOrbitTool?
    @State private var layerCloud = false
    @State private var layers = DutyOrbitLayers()
    @State private var survey = DutyOrbitSurvey()
    @State private var replay: DutyOrbitReplay?
    @State private var replaySpeed = 1
    @State private var fineStep = false
    @State private var showingTimeline = false
    @State private var showingDetails = false
    @State private var showPlaces = true
    @State private var showSky = false
    @State private var confirmWeather = false
    #if targetEnvironment(simulator)
    @State private var stress = DutyGlobeStress()
    #endif
    @State private var mapCamera = DutyGlobeMap.Camera()
    @State private var mapViewport = DutyGlobeMap.Viewport()
    @State private var mapVisible = false
    @State private var allowTiles = false
    @State private var askForTiles = false
    @State private var tool: DutyOrbitTool?
    @State private var target: DutyGlobe.Station?
    @State private var lastResult: DutyOrbitResult?
    @State private var resume = false
    @State private var showingHelp = false
    @State private var picking = false
    @State private var pending: URL?
    @State private var failure: String?
    @State private var pins: [DutyGlobe.Station] = []
    @State private var passes: DutyPlanner.Passes?
    @State private var history = false
    @State private var loadedStamp: String?

    let reviewDate: Date?

    @StateObject private var bookmarks: DutyOrbitBookmarks
    let onClose: () -> Void
    init(reviewDate: Date?, startImaging: Bool, owner: String?, onClose:@escaping () -> Void) {
        self.onClose = onClose
        _openImaging = State(initialValue: startImaging)
        _bookmarks = StateObject(wrappedValue: DutyOrbitBookmarks(owner: owner))
        self.reviewDate = reviewDate
        if reviewDate != nil || !AppStore.isDemo {
            let date = reviewDate ?? Date()
            _trayOpen = State(initialValue: true)
            _clock = State(initialValue: .init(at: date))
            _following = State(initialValue: false)
        } else {
            let epoch = Date()
            let example = DutyGlobe.Dataset.demo(epoch: epoch)
            _demo = State(initialValue: true)
            _data = State(initialValue: example)
            _selected = State(initialValue: example.tracks.first?.name ?? "")
            _clock = State(initialValue: .init(at: epoch))
        }
    }

    private var orbitIDs: [String] { data.tracks.map(\.id) }
    private var activeFleet: DutyOrbitSelection {
        var next = fleet ?? DutyOrbitSelection(ids: orbitIDs, focus: selected)
        if !selected.isEmpty { next.track(selected) }
        return next
    }

    private var sampleFile: Bool {
        guard let imported else { return false }
        return imported.tracks.contains { $0.name.hasPrefix("模拟星") || $0.name.hasPrefix("SIM-") }
    }
    private var useLocal: Bool { !demo && !sampleFile && !AppStore.isDemo }
    private var wide: Bool { width == .regular && !textSize.isAccessibilitySize }
    private var planStamp: String {
        guard useLocal else { return "" }
        if reviewDate != nil { return "review-local" }
        return DutyExecutionSource.active(store, now: Date())?.stamp ?? "none"
    }
    private var source: String {
        if demo { return "模拟数据" }
        if generatedBy == .elements { return data.tracks.first?.precisionLabel ?? "六根数" }
        if generatedBy == .jilin || generatedBy == .tle { return catalogTitle }
        if sampleFile { return "示例导入" }
        if imported?.tracks.first?.isOEM == true { return data.tracks.first?.precisionLabel ?? "本机 OEM" }
        return imported == nil ? "未载入星历" : "本机 CSV"
    }

    private var sceneData: DutyGlobe.Dataset {
        guard let target else { return data }
        return data.addingStations([target])
    }

    var body: some View {
        let display = activeFleet
        let frame = DutyGlobeFrame(data: sceneData, name: selected, date: clock.date, minimum: minimum,
                                   displayed: display.display, labels: display.labels, trails: display.trails,
                                   layers: layers, survey: survey, replay: replay, target: target?.point)
        let _ = frame.cluster = { [playing = $playing, nearby = $nearby, tool, pending] ids in
            guard tool == nil, pending == nil else { return }
            playing.wrappedValue = false
            nearby.wrappedValue = ids
        }
        GeometryReader { bounds in
            overview(frame, available: bounds.size.width, height: bounds.size.height)
        }
        .confirmationDialog("选择重叠区域的卫星",isPresented:Binding(get:{ !nearby.isEmpty },set:{ if !$0 { nearby = [] } }),titleVisibility:.visible) {
            ForEach(nearby,id:\.self) { id in
                Button("🛰️ " + id) { if activeFleet.display.contains(id) { select(id) } }
            }
            Button("取消",role:.cancel) { nearby = [] }
        }
        .sheet(item: $tool) { active in
            sheet(active).environmentObject(bookmarks)
                .orbitPageSize(width == .regular && (active == .elements || active == .imaging || active == .precision))
        }
        .sheet(isPresented: $showLayers, onDismiss: {
            if let item = layerAction { layerAction = nil; open(item) }
            if layerCloud { layerCloud = false; if showSky { showSky = false } else { confirmWeather = true } }
        }) {
            DutyOrbitLayerSheet(layers: $layers, names: $showPlaces, labels: fleetBinding(\.labels),
                                trails: fleetBinding(\.trails), frame: frame, map: mapVisible,
                                scene: !mapVisible && !flat && DutyGlobeCanvas.hasGPU, clouds: showSky,
                                allowFiles: useLocal && !AppAccountManager.shared.isExternalRestricted,
                                toggleCloud: { layerCloud = true },
                                cloudPoint: !AppStore.isDemo && (target != nil || frame.focus != nil) ? { layerAction = .weather } : nil,
                                locate: { position in
                                    focusOn(.init(name:"网格中心 · " + position.orbitLabel,point:position))
                                    if !mapVisible && !flat { aim(.site) }
                                }, aim: aim)
        }
        .environmentObject(bookmarks)
        .safeAreaInset(edge:.top,spacing:0) {
            if !expanded { globeHeader }
        }
        .statusBarHidden(expanded)
        .task(id: openImaging && !data.tracks.isEmpty && tool == nil && pending == nil) {
            guard openImaging, !data.tracks.isEmpty, tool == nil, pending == nil else { return }
            // Wait until the source picker has dismissed before presenting the analysis.
            await Task.yield()
            if !AppStore.isDemo { try? await Task.sleep(nanoseconds: 400_000_000) }
            guard !Task.isCancelled, tool == nil else { return }
            openImaging = false
            open(.imaging)
        }
        .sheet(isPresented: $showingHelp) { DutyGlobeHelp(source: source) }
        .alert("开启 Apple 地图？", isPresented: $askForTiles) {
            Button("继续使用离线地球", role: .cancel) {}
            Button("开启实景地图") { allowTiles = true; flat = false; mapVisible = true }
        } message: {
            Text("默认显示卫星影像与地名，覆盖和清晰度因地区而异。Apple 地图会收到浏览区域的图块请求。星历文件不上传。仅查看允许联网的区域。")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): pending = url
            case .failure: failure = "无法打开所选文件，请重试。"
            }
        }
        .alert("星历", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("知道了") { failure = nil }
        } message: { Text(failure ?? "") }
        .alert("加载全球红外云图？", isPresented: $confirmWeather) {
            Button("取消", role: .cancel) {}
            Button("加载云图") { showSky = true }
        } message: {
            Text("从 NOAA 下载整幅卫星红外图，不发送选点或轨道。主要覆盖南北纬 60° 之间，按小时更新，通常滞后 2 至 3 小时。图像反映亮温，不能直接读出云量百分比。")
        }
        .task(id: showSky && phase == .active) {
            while !Task.isCancelled, showSky, phase == .active {
                await sky.load()
                do { try await Task.sleep(nanoseconds: 3_600_000_000_000) }
                catch { break }
            }
        }
        .task(id: pending) { if let pending { await load(pending) } }
        .task(id: playing) { if playing { await playback() } }
        .task(id: planStamp) { await loadLocal() }
        .onChange(of: store.settings.passPlanOperators) { _ in
            if useLocal { closeReplay(); lastResult = nil; target = nil; refreshPins() }
        }
        .onChange(of: phase) { if $0 != .active { playing = false } }
        .onDisappear { playing = false }
    }

    private var globeHeader: some View {
        HStack(spacing:6) {
            Button {
                playing = false
                onClose()
            } label: {
                Image(systemName:"chevron.backward").font(.headline)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.accessibilityLabel("返回").accessibilityIdentifier("duty.globe.close")
            Text("三维地球").font(.headline).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("duty.globe.title")
            Spacer(minLength:0)
            if !AppStore.isDemo {
                Button { open(.jilin) } label: {
                    ViewThatFits(in:.horizontal) {
                        Text("吉林一号").font(.subheadline.weight(.semibold)).fixedSize()
                        Image(systemName:"sparkles")
                    }.frame(minWidth:44,minHeight:44)
                }
                .accessibilityLabel("吉林一号星座中心")
                .accessibilityIdentifier("duty.orbit.jilin")
                .disabled(pending != nil)
            }
            Button { playing = false; showingHelp = true } label: {
                Image(systemName:"questionmark.circle").frame(width:44,height:44)
            }.accessibilityLabel("使用说明和示例")
        }.buttonStyle(.plain).foregroundStyle(.white)
            .padding(.horizontal,8).padding(.vertical,3)
            .background(Color(red:0.02,green:0.04,blue:0.10))
    }

    private func overview(_ frame: DutyGlobeFrame, available: CGFloat, height: CGFloat) -> some View {
        let split = (!expanded || survey.active || replay != nil)
            && ((wide && available >= 750) || (height < 525 && available > 595))
        let horizontalFull = expanded && height < 525
        let layout = split ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let inspectorWidth = max(285, min(395, available * 0.43))
        let details = deckHeight(height)
        return layout {
            VStack(spacing: 0) {
                modeBar
                viewport(frame)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.02, green: 0.04, blue: 0.1))
            if !horizontalFull || survey.active || replay != nil {
                deck(frame, split: split)
                    .frame(width: split ? inspectorWidth : nil, height: split ? height : details)
            }
        }
        .background(DS.Palette.cardSurface)
        .frame(width: available, height: height)
    }

    private func deckHeight(_ height: CGFloat) -> CGFloat {
        let leastMap = min(height * 0.52, mapVisible ? 302 : 260)
        let maximum = max(140, height - leastMap)
        if survey.active { return min(maximum, textSize >= .xxLarge ? 290 : 211) }
        if replay != nil { return min(maximum, textSize >= .xxLarge ? 400 : 330) }
        if expanded { return min(maximum, showingTimeline ? 150 : 98) }
        if trayOpen { return min(maximum, height * 0.6) }
        if showingTimeline { return maximum }
        let extra: CGFloat = (target == nil ? 0 : 53) + (lastResult == nil ? 0 : 49)
        let dynamic: CGFloat = textSize >= .xxLarge ? 130 : 0
        return min(maximum, 248 + extra + dynamic + (showSky ? 35 : 0))
    }

    private func deck(_ frame: DutyGlobeFrame, split: Bool) -> some View {
        VStack(spacing: 0) {
            if !expanded && !survey.active && replay == nil {
                drawerHandle(split: split)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if survey.active {
                        DutyOrbitSurveyTools(survey: $survey, hasTrack: !data.tracks.isEmpty) { open(.imaging) }
                    } else if let replay {
                        if let target { selection(target) }
                        DutyOrbitReplayControls(frame: frame, replay: replay, clock: $clock, playing: $playing,
                                                speed: $replaySpeed, reverse: $reverse, layers: $layers, displayTime: $displayTime,
                                                scene: !mapVisible && !flat && DutyGlobeCanvas.hasGPU,
                                                aim: aim, toggle: togglePlayback, close: closeReplay)
                    } else if expanded {
                        if !data.tracks.isEmpty {
                            timeline(frame, full: true)
                        } else {
                            Button("载入轨道数据") { expanded = false; trayOpen = true }
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    } else if trayOpen {
                        details(frame)
                    } else {
                        dashboard(frame, split: split)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
                .frame(maxWidth: .infinity)
            }
            .id(survey.active ? "survey" : replay != nil ? "replay" : trayOpen ? "library" : "track")
        }
        .background(Color(light: 0xF3F6FA, dark: 0x0C1628))
        .overlay(alignment: split ? .leading : .top) {
            if split { Rectangle().fill(Color.secondary.opacity(0.2)).frame(width: 1) }
            else { Divider() }
        }
    }

    private func drawerHandle(split: Bool) -> some View {
        Button { changeTray(!trayOpen) } label: {
            HStack(spacing: 8) {
                Image(systemName: trayOpen ? "globe.asia.australia" : "square.stack.3d.up")
                Text(trayOpen ? "返回分析" : "轨道与工具")
                Spacer()
                if !split {
                    Capsule().fill(.secondary.opacity(0.45)).frame(width: 34, height: 4)
                }
                Spacer()
                if !data.tracks.isEmpty {
                    Text("\(data.tracks.count) 颗").monospacedDigit().foregroundStyle(.secondary)
                }
                Image(systemName: trayOpen ? "chevron.down" : "chevron.up").font(.caption2)
            }
            .font(.caption.weight(.semibold)).padding(.horizontal, 17)
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("duty.globe.details")
        .accessibilityValue(trayOpen ? "已展开" : "已收起")
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { drag in
            let amount = drag.translation.height
            if abs(amount) > 15 { changeTray(amount < 0) }
        })
    }

    private func changeTray(_ open: Bool) {
        playing = false
        showingTimeline = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { trayOpen = open }
    }

    @ViewBuilder private func dashboard(_ frame: DutyGlobeFrame, split: Bool) -> some View {
        if !data.tracks.isEmpty {
            satellitePicker(frame)
        } else {
            Button { changeTray(true) } label: {
                Label("载入星历或轨道根数", systemImage: "plus.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(.white).background(DS.Palette.accentFill, in: Capsule())
            }
        }
        if let target { selection(target) }
        if !data.tracks.isEmpty {
            queries
        }
        if showSky { cloudStatus }
        if !data.tracks.isEmpty {
            Divider()
            timeline(frame, full: false)
            if showingTimeline { transport }
            if frame.focus == nil || split { trackDetails(frame) }
            if split {
                if let site = target { DutyPointInspector(frame: frame, site: site) }
                DutyOrbitRail(data:data,selected:selected,report:lastResult,instant:clock.date,
                              displayTime:displayTime,focus:focusedWindow?.id,choose:select,jump:jump)
            }
        }
    }

    @ViewBuilder private func details(_ frame: DutyGlobeFrame) -> some View {
        if let reviewDate {
            Button {
                playing = false
                clock.seek(reviewDate)
                let track = data.tracks.first(where: { $0.name == selected && $0.position(at: reviewDate) != nil })
                    ?? data.tracks.first(where: { $0.position(at: reviewDate) != nil })
                if let track { select(track.name) }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("回到复盘时刻 · " + reviewDate.formatted(date: .abbreviated, time: .standard),
                          systemImage: "clock.arrow.circlepath").font(.headline)
                    Text(data.tracks.contains(where: { $0.position(at: reviewDate) != nil })
                        ? "按本次载入的星历重算。未使用当前数传计划。"
                        : "复盘时刻没有可用轨迹，请导入覆盖该时刻的获准星历。")
                        .font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
        }
        if openImaging {
            Label("载入轨道后将进入成像分析", systemImage: "viewfinder").font(.subheadline)
        }
        layerTools(frame)
        orbitSources
        if !data.tracks.isEmpty {
            trackDetails(frame)
        }
        if let site = target { DutyPointInspector(frame: frame, site: site) }
        if useLocal || !frame.contacts.isEmpty {
            DutyGlobeStations(frame: frame, minimum: $minimum, local: useLocal, pins: pins, center: choose)
        }
        if useLocal && reviewDate == nil { localPlans() }
        if !data.tracks.isEmpty {
            DutyOrbitRail(data:data,selected:selected,report:lastResult,instant:clock.date,
                              displayTime:displayTime,focus:focusedWindow?.id,choose:select,jump:jump)
        }
        transport
        Text("长按地图选点。点按轨迹跳至对应时刻。可见性按 WGS84 估算，未计地形和折射。三维高度可在图层中切换比例。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func jump(_ window: DutyGlobeAccess.Window) {
        playing = false
        selected = window.track
        if let lastResult { minimum = lastResult.minimum }
        clock.seek(window.peak)
        focusOn(window.station)
    }

    private func localPlans() -> some View {
        TimelineView(.everyMinute) { context in
            let now = max(context.date, Date())
            if let batch = DutyExecutionSource.active(store, now: now) {
                if loadedStamp == batch.stamp, let passes,
                   DutyExecution.eligible(importedAt: passes.batchDate, now: now) {
                    DutyGlobePlans(passes: passes, history: history, now: now, data: data, pins: pins, source: source, epochs: epochs,
                                   minimum: minimum, pause: { playing = false }) { time, track, station in
                        guard DutyExecutionSource.active(store, now: Date())?.stamp == batch.stamp else { return }
                        playing = false
                        layers.camera = .free
                        mapVisible = false
                        allowTiles = false
                        mapCamera = .init()
                        mapViewport = .init()
                        target = station
                        selected = track?.id ?? ""
                        following = station == nil
                        clock.seek(time)
                        if let station {
                            center(station.point)
                        } else { center(track?.position(at: time)) }
                        trayOpen = false
                    }
                    .id(batch.stamp + "-" + String(sceneRevision))
                } else {
                    ProgressView("读取本机数传计划")
                }
            } else {
                NavigationLink { DutyExecutionView() } label: {
                    Label("暂无有效计划，查看数传执行", systemImage: "calendar.badge.clock")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.buttonStyle(.bordered)
            }
        }
    }

    private var modeBar: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                modeButton("三维", "globe.asia.australia.fill", map: false)
                modeButton("平面", "map", map: false, planar: true)
                modeButton("实景", "map.fill", map: true)
            }
            .padding(3)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
            Button { open(.places) } label: {
                Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
            }.accessibilityLabel("查地点").accessibilityIdentifier("duty.orbit.places")
            Button { playing = false; showLayers = true } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
            }.accessibilityLabel("视角与图层").accessibilityIdentifier("duty.globe.layers")
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func changeMode(map:Bool,planar:Bool) {
        playing = false
        layers.camera = .free
        if map && !allowTiles { askForTiles = true; return }
        guard mapVisible != map || (!map && flat != planar) else { return }
        var update = Transaction(animation:nil)
        update.disablesAnimations = true
        withTransaction(update) {
            mapVisible = map
            flat = planar
        }
    }

    private func modeButton(_ title: String, _ icon: String, map: Bool, planar: Bool = false) -> some View {
        let active = mapVisible == map && (map || flat == planar)
        return Button {
            changeMode(map:map,planar:planar)
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: icon).fixedSize()
                Text(title).fixedSize()
                Image(systemName: icon)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? Color.white : .white.opacity(0.72))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(active ? Color(red: 0.18, green: 0.39, blue: 0.88) : .clear, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(map ? "duty.globe.map" : planar ? "duty.globe.flat" : "duty.globe.earth")
    }

    private var queries: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(spacing: 6) {
            layout {
                queryButton(target == nil ? .forward : .reverse, icon: "antenna.radiowaves.left.and.right",
                            title: "过境分析", hint: "选择卫星、站点或经纬度，计算可见时段")
                queryButton(.imaging, icon: "viewfinder", title: "成像分析", hint: "比较成像方向、侧摆角和覆盖")
            }
            if let lastResult {
                Button { open(lastResult.mode, resumeResult: true) } label: {
                    HStack {
                        lastWindow(lastResult)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityHint("返回上次过境查询的所有窗口").accessibilityIdentifier("duty.orbit.last")
            }
        }.disabled(pending != nil)
    }

    @ViewBuilder private func lastWindow(_ lastResult:DutyOrbitResult) -> some View {
        if let event = focusedWindow {
            let active = event.start <= clock.date
            let date = active ? event.end : event.start
            VStack(alignment:.leading,spacing:3) {
                Label((active ? "窗口内 · " : "下一窗 · ") + event.station.name,
                      systemImage:active ? "dot.radiowaves.left.and.right" : "clock").lineLimit(1)
                let text = active ? (event.clippedEnd ? "截取终点" : "出站") : (event.clippedStart ? "截取起点" : "入站")
                Text(text + " " + String(displayTime.stamp(date,milliseconds:false).dropFirst(5))
                     + " · " + displayTime.rawValue).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        } else {
            Label("上次查询 · \(lastResult.report.windows.count) 个窗口", systemImage:"clock.arrow.circlepath")
        }
    }

    private func queryButton(_ item: DutyOrbitTool, icon: String, title: String, hint: String) -> some View {
        let imaging = item == .imaging
        let tint = imaging ? Color(light:0x006953, dark:0x63EBC3) : Color(light:0x124DB5, dark:0x96C4FF)
        let surface = imaging ? Color(light:0xD9F3EC, dark:0x103133) : Color(light:0xDBE9FF, dark:0x152F54)
        return Button { open(item) } label: {
            Label(title, systemImage:icon)
                .font(.body.weight(.semibold)).foregroundStyle(tint)
                .fixedSize(horizontal:false, vertical:true)
                .padding(.horizontal,6).frame(maxWidth:.infinity,minHeight:50)
                .background(surface, in:RoundedRectangle(cornerRadius:16,style:.continuous))
                .contentShape(Rectangle())
        }.buttonStyle(PressableStyle()).accessibilityHint(hint)
            .accessibilityIdentifier(imaging ? "duty.imaging.open" : "duty.orbit.forward")
    }

    private var orbitSources: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("轨道数据", systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                Spacer()
                Text(source).font(.caption).foregroundStyle(.secondary)
            }
            sourceBar
            if !AppStore.isDemo { DutyPrecisionButton(table: $orientation).frame(minHeight: 44) }
            if !demo && !epochs.isEmpty {
                let expired = epochs.values.filter { abs(clock.date.timeIntervalSince($0)) > 172800 }.count
                Text("已载入 \(epochs.count) 颗 · 距历元超过 48 小时 \(expired) 颗")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(expired > 0 ? DS.Palette.warning : DS.Palette.textSecondary)
            }
            Divider()
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if !AppStore.isDemo {
                    Button { open(.tle) } label: {
                        Label("两行码 / OMM", systemImage: "doc.text")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.accessibilityIdentifier("duty.orbit.tle")
                }
                Button { open(.elements) } label: {
                    Label("手输六根数", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.accessibilityIdentifier("duty.orbit.elements")
            }
            if !AppStore.isDemo {
                Divider()
                layout {
                    Button { open(.paste) } label: {
                        Label("粘贴星历", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Button { playing = false; showingHelp = true } label: {
                        Label("格式与示例", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
        }.font(.subheadline.weight(.medium)).disabled(pending != nil).card()
    }

    private func open(_ item: DutyOrbitTool, resumeResult: Bool = false) {
        playing = false
        resume = resumeResult
        if (item == .forward || item == .reverse || item == .samples || item == .sky || item == .fleet || item == .imaging), data.tracks.isEmpty {
            failure = "请先选「吉林一号」或在「轨道数据」中载入卫星。"
            return
        }
        tool = item
    }

    private func selection(_ site: DutyGlobe.Station) -> some View {
        HStack {
            Button { open(.reverse) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label(site.name.hasPrefix("选定点 · ") ? "从此处查星" : site.name + " · 查星", systemImage: "mappin.circle.fill")
                        .multilineTextAlignment(.leading)
                    Text(site.point.orbitLabel).monospacedDigit().font(.footnote)
                }
            }.accessibilityIdentifier("duty.orbit.fromPin")
            Spacer()
            if replay != nil {
                if !AppStore.isDemo {
                    Button { open(.weather) } label: {
                        Label("云量", systemImage: "cloud.sun").font(.subheadline).frame(minHeight: 44)
                    }.accessibilityIdentifier("duty.globe.replay.weather")
                }
            } else {
                pointActions(site)
                Button { clearTarget() } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("清除选点并跟随卫星")
            }
        }.padding(.horizontal, 8)
    }

    private func pointActions(_ site: DutyGlobe.Station) -> some View {
        Menu {
            Button { open(.reverse) } label: { Label("从此处查星",systemImage:"scope") }
            Button { open(.imaging) } label: { Label("成像分析",systemImage:"viewfinder") }
            Button { open(.sky) } label: { Label("天空视图",systemImage:"binoculars") }
            if !AppStore.isDemo {
                Button { open(.weather) } label: { Label("查看云量",systemImage:"cloud.sun") }
            }
            Button {
                playing = false
                survey = DutyOrbitSurvey(active:true)
                survey.append(site.point)
            } label: { Label("从这里开始测量",systemImage:"ruler") }
            if !flat && !mapVisible && DutyGlobeCanvas.hasGPU {
                Button { aim(.site) } label: { Label("放大此处",systemImage:"plus.magnifyingglass") }
            }
        } label: {
            Image(systemName:"ellipsis.circle").frame(width:44,height:44)
        }
        .accessibilityLabel("选点操作")
        .accessibilityIdentifier("duty.world.point.actions")
    }

    private func choose(_ point: DutyGlobe.Point) {
        if survey.active { survey.append(point); return }
        let matching = data.stations.filter {
            $0.point.latitude == point.latitude && $0.point.longitude == point.longitude && $0.point.altitude == point.altitude
        }
        focusOn(matching.count == 1 ? matching[0] : .init(name: "选定点 · " + point.orbitLabel, point: point))
    }

    private func focusOn(_ station: DutyGlobe.Station) {
        closeReplay()
        survey = DutyOrbitSurvey()
        trayOpen = false
        layers.camera = .free
        target = station
        following = false
        center(station.point)
    }

    private func seek(_ time: Date) {
        closeReplay()
        trayOpen = false
        clock.seek(time)
        following = target == nil
        center(target?.point ?? data.tracks.first(where: { $0.id == selected })?.position(at: time))
    }

    @ViewBuilder private func sheet(_ active: DutyOrbitTool) -> some View {
        switch active {
        case .precision:
            DutyPrecisionCenter(data:data,selected:selected,source:source,date:clock.date,target:target,orientation:orientation)
        case .fleet:
            DutyOrbitPicker(tracks: data.tracks, initial: activeFleet, publicCatalog: generatedBy == .jilin && !demo) { selection in
                fleet = selection
                if selected != selection.focus { select(selection.focus) }
            }
        case .imaging:
            DutyImagingView(data: data, selected: activeFleet.analysis, target: target, time: clock.date,
                            source: source, initialRegion: survey.region,
                            initialElevation: useLocal ? layers.terrain?.grid : nil) { id, site, time, result in
                selected = id
                clock.seek(time)
                focusOn(site)
                expanded = false
                layers.showImaging = true
                replaySpeed = 1
                reverse = false
                replay = result
                layers.useAttitude = result.attitude != nil
                if time < result.candidate.window.start || time > result.candidate.window.end {
                    replay?.wholePass = true
                }
                if !flat && !mapVisible && DutyGlobeCanvas.hasGPU {
                    let valid = !layers.useAttitude || result.attitude?.axis(id,at:time) != nil
                    aim(valid && result.candidate.swath != nil ? .payload : .site)
                }
            }
        case .sky:
            DutySkyView(data: data, source: source, date: clock.date, target: target, selected: selected, minimum: minimum) { name, site, date in
                selected = name
                clock.seek(date)
                focusOn(site)
                trayOpen = false
            }
        case .places:
            DutyGlobePlaces { place in
                // Stations use names as identifiers. Never alias a search result
                // to a different station just because its name happens to match.
                if let duplicate = data.stations.first(where: { $0.name == place.name }),
                   duplicate.point.latitude != place.point.latitude || duplicate.point.longitude != place.point.longitude
                    || duplicate.point.altitude != place.point.altitude {
                    focusOn(.init(name: place.name + " · " + place.point.orbitLabel, point: place.point))
                } else {
                    focusOn(place)
                }
                trayOpen = false
            }
        case .weather:
            if let point = target?.point ?? data.tracks.first(where: { $0.id == selected })?.position(at: clock.date) {
                DutyCloudCoverPanel(point: .init(latitude: point.latitude, longitude: point.longitude),
                                    selection: clock.date, windows: replay.map { [$0.candidate.window] } ?? [],
                                    imaging: replay != nil, region: replay?.region, swath: replay?.candidate.swath)
            }
        case .forward, .reverse:
            DutyGlobeSearch(mode: active, data: data, source: source, selected: selected,
                            time: clock.date, target: target, minimum: minimum, analysis: activeFleet.analysis, last: $lastResult, resume: resume) { window, date, angle in
                selected = window.track
                minimum = angle
                clock.seek(date)
                focusOn(window.station)
                trayOpen = false
            }
        case .samples:
            if let track = data.tracks.first(where: { $0.id == selected }) ?? data.tracks.first {
                DutyOrbitSamples(track: track, source: source, date: clock.date) { time in
                    selected = track.id
                    seek(time)
                    trayOpen = false
                }
            }
        case .elements:
            DutyOrbitElements(orientation: $orientation) { dataset in
                install(dataset, generated: .elements)
                trayOpen = false
            }
        case .jilin, .tle:
            if !AppStore.isDemo {
                DutyOrbitCatalog(online: active == .jilin, orientation: $orientation,
                                 stations: useLocal ? data.stations : [], target: useLocal ? target : nil) { dataset, epochs, origin in
                    install(dataset, generated: origin == .local ? .tle : .jilin, epochs: epochs)
                    catalogTitle = origin.title
                    trayOpen = false
                    if dataset.tracks.count > 1, target == nil, DutyGlobeCanvas.hasGPU {
                        aim(.constellation)
                    }
                }
            }
        case .paste:
            if !AppStore.isDemo {
                DutyOrbitPaste(orientation: $orientation) { dataset in
                    guard !AppAccountManager.shared.isExternalRestricted else { return }
                    install(dataset)
                    trayOpen = false
                }
            }
        }
    }

    private var sourceBar: some View {
        let stack = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return stack {
            if !AppStore.isDemo {
                if reviewDate == nil {
                    Picker("数据源", selection: Binding(get: { demo }, set: { switchSource(demo: $0) })) {
                        Text("本机").tag(false)
                        Text("模拟").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                    .disabled(pending != nil)
                }
                Spacer(minLength: 0)
                if pending != nil {
                    ProgressView("读取中")
                } else {
                    Button { playing = false; picking = true } label: {
                        Label(imported == nil ? "导入星历" : "更换文件", systemImage: "square.and.arrow.down")
                            .frame(minHeight: 44)
                    }
                }
            } else {
                if !demo {
                    Button("返回演示轨道") { clearImport() }
                } else {
                    Label("演示模式 · 仅使用模拟数据", systemImage: "play.rectangle")
                }
            }
        }
    }

    private func viewport(_ frame: DutyGlobeFrame) -> some View {
        Group {
            if mapVisible, allowTiles {
                DutyGlobeMap(frame: frame, target: target?.point, revision: cameraRevision,
                             pick: choose, seek: seek, clouds: showSky ? sky.image : nil,
                             select: select, offline: { changeMode(map:false,planar:true) },
                             camera: $mapCamera, viewport: mapViewport)
            } else {
                DutyGlobeCanvas(frame: frame, following: $following, center: cameraTarget,
                                centerRevision: cameraRevision, select: select, pickGround: choose,
                                seek: seek, releaseCamera: { layers.camera = .free },
                                showPlaces: showPlaces, clouds: showSky ? sky.image : nil, flat: flat)
            }
        }
        .id(sceneRevision)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay {
            if !mapVisible, !flat, layers.camera == .sensor, frame.payloadAim != nil, DutyGlobeCanvas.hasGPU {
                DutyWorldFinder()
            }
        }
        #if targetEnvironment(simulator)
        // No stress code is compiled into a device archive. Advance only after
        // the new viewport has mounted. MapKit still requires explicit consent.
        .task(id:allowTiles && phase == .active ? stress.count : -1) {
            guard AppStore.isDemo, ProcessInfo.processInfo.arguments.contains("-orbitTransitionStress"),
                  phase == .active, allowTiles, !stress.complete else { return }
            do { try await Task.sleep(nanoseconds:300_000_000) } catch { return }
            guard !Task.isCancelled, phase == .active else { return }
            let step = stress.count
            stress.record()
            if step == DutyGlobeStress.steps {
                changeMode(map:false,planar:false)
            } else {
                switch step % 5 {
                case 0: expanded = true
                case 1: changeMode(map:false,planar:false)
                case 2: expanded = false
                case 3: changeMode(map:false,planar:true)
                default: changeMode(map:true,planar:false)
                }
            }
        }
        .overlay {
            if stress.complete {
                Text(stress.report).font(.caption).foregroundStyle(.white)
                    .padding(8).background(.black.opacity(0.7))
                    .accessibilityIdentifier("duty.globe.transitions")
            }
        }
        #endif
        .overlay(alignment: .topLeading) { provenance(frame) }
        .overlay(alignment: .topTrailing) {
            if expanded && !mapVisible {
                fullMenu(frame).foregroundStyle(.white).background(.black.opacity(0.58), in: Circle()).padding(10)
            }
        }
        .overlay(alignment: .bottomLeading) { canvasTools(frame) }
        .overlay(alignment: .bottomTrailing) {
            if !mapVisible {
                Button {
                    layers.camera = .free
                    following = !following && frame.focus != nil
                    center(following ? frame.focus : target?.point ?? frame.contacts.first?.station.point)
                } label: {
                    Image(systemName: following && frame.focus != nil ? "location.fill" : "scope")
                        .foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .accessibilityLabel(following && frame.focus != nil ? "停止跟随" : "回到目标")
                .padding(10)
            }
        }
    }

    private func provenance(_ frame: DutyGlobeFrame) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(source).lineLimit(2)
                if expanded, let point = frame.focus { Text("\(Int(point.altitude.rounded())) km").monospacedDigit() }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(0.58), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(demo ? "duty.globe.demo" : "duty.globe.local")
            if !mapVisible && !flat && layers.camera != .free {
                DutyWorldHUD(frame: frame)
            }
            if let id = frame.track?.id.split(separator: " ").last, !demo,
               let epoch = epochs[String(id)], abs(clock.date.timeIntervalSince(epoch)) > 172800 {
                Label("距历元超过 48 小时", systemImage: "clock.badge.exclamationmark")
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.68), in: Capsule())
            }
            if showSky, (expanded || replay != nil || survey.active || trayOpen), let observed = sky.observed, sky.image != nil {
                Text("红外观测 " + observed.formatted(date: .abbreviated, time: .shortened))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.58), in: Capsule())
            }
        }
        .font(.caption.weight(.semibold)).foregroundStyle(.white)
        .padding(.leading, 10).padding(.top, 10).padding(.trailing, 62)
        .allowsHitTesting(false)
    }

    private func canvasTools(_ frame: DutyGlobeFrame) -> some View {
        VStack(spacing: 6) {
            if expanded && mapVisible {
                fullMenu(frame).foregroundStyle(.white).background(.black.opacity(0.58), in: Circle())
            }
            if replay == nil {
                Button {
                    playing = false
                    trayOpen = false
                    survey = DutyOrbitSurvey(active: !survey.active)
                } label: {
                    Image(systemName: "ruler")
                        .font(.headline).foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(survey.active ? Color.blue : Color.black.opacity(0.58), in: Circle())
                }
                .accessibilityLabel(survey.active ? "结束测量" : "地图测量")
                .accessibilityIdentifier("duty.globe.measure")
            }
            Button {
                expanded.toggle()
            } label: {
                Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.headline).foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(.black.opacity(0.65), in: Circle())
            }
            .accessibilityLabel(expanded ? "退出全屏" : "全屏操作")
            .accessibilityIdentifier("duty.globe.expand")
        }
        .padding(.leading, 10).padding(.bottom, mapVisible ? 42 : 10)
    }

    private func layerTools(_ frame: DutyGlobeFrame) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            let tools = textSize >= .xxLarge && !expanded ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            tools {
                Button { open(.precision) } label: {
                    Label("精度中心", systemImage: "scope").frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }.accessibilityIdentifier("duty.precision.open")
                Button { open(.sky) } label: {
                    Label("天空视图", systemImage: "circle.hexagongrid")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }.accessibilityIdentifier("duty.orbit.skyview").disabled(data.tracks.isEmpty)
                Button {
                    if showSky { showSky = false } else { confirmWeather = true }
                } label: {
                    Label(showSky ? "关云图" : "云图", systemImage: showSky ? "cloud.fill" : "cloud")
                        .frame(minWidth: 60, minHeight: 44)
                        .contentShape(Rectangle())
                }.accessibilityIdentifier("duty.orbit.sky")
                if !AppStore.isDemo {
                    Button { open(.weather) } label: {
                        Label("云量", systemImage: "cloud.sun")
                            .frame(minWidth: 60, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("duty.orbit.cover")
                    .disabled(target == nil && frame.focus == nil)
                }
            }.font(.footnote.weight(.semibold))
            if showSky { cloudStatus }
        }
    }

    @ViewBuilder private var cloudStatus: some View {
        Group {
            if let error = sky.error { Text(error).foregroundStyle(DS.Palette.warning) }
            else if let date = sky.observed, sky.image != nil {
                Text("NOAA · 红外观测 " + date.formatted(date:.abbreviated,time:.shortened) + " · 独立于推演时刻")
            } else { ProgressView("正在获取 NOAA 红外观测") }
        }.font(.caption).padding(.horizontal,6).padding(.bottom,4)
    }

    private func fullMenu(_ frame: DutyGlobeFrame) -> some View {
        Menu {
            if !mapVisible { Button(showPlaces ? "隐藏地名" : "显示地名") { showPlaces.toggle() } }
            if let site = target {
                Button("取消选点 · " + site.point.orbitLabel) { clearTarget() }
            }
            Button("视角与图层") { playing = false; showLayers = true }
            Button("轨道数据与站点") { expanded = false; survey = DutyOrbitSurvey(); closeReplay(); trayOpen = true }
            Button(showSky ? "关闭红外云图" : "加载红外云图") {
                if showSky { showSky = false } else { confirmWeather = true }
            }
            if !AppStore.isDemo { Button("云量") { open(.weather) }.disabled(target == nil && frame.focus == nil) }
            Button("卫星与轨道") { open(.fleet) }
            Button("成像分析") { open(.imaging) }
            Button("过境分析") { open(target == nil ? .forward : .reverse) }
            Button("星下点轨迹") { open(.samples) }
            Button("天空视图") { open(.sky) }
            Button(playing ? "暂停" : "播放") { togglePlayback() }.disabled(data.tracks.isEmpty || survey.active)
            Button("退出全屏") { expanded = false }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
        }.accessibilityLabel("全屏操作菜单").accessibilityIdentifier("duty.globe.menu")
    }

    @ViewBuilder private func trackDetails(_ frame: DutyGlobeFrame) -> some View {
        DisclosureGroup("轨道详情与星下点轨迹", isExpanded: $showingDetails) {
            VStack(alignment: .leading, spacing: 8) {
                if !demo, let name = frame.track?.name, let key = name.split(separator: " ").last,
                   let epoch = epochs[String(key)] {
                    Text("根数历元 " + epoch.ISO8601Format()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if abs(clock.date.timeIntervalSince(epoch)) > 172800 {
                        Text("推演时刻距历元超过 48 小时，请核对更新的根数。").font(.footnote).foregroundStyle(DS.Palette.warning)
                    }
                }
                Button {
                    open(.samples)
                } label: {
                    HStack {
                        Text(clock.date, format: .dateTime.month().day().hour().minute().second())
                        Spacer()
                        Label("星下点轨迹", systemImage: "list.bullet")
                    }.font(.subheadline.monospacedDigit()).frame(minHeight: 44)
                }.accessibilityIdentifier("duty.orbit.coordinates")
                if let position = frame.focus {
                    let daylight = position.normal.dot(frame.sunlight.normal) > 0
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        Text(position.orbitLabel)
                        Spacer(minLength: 0)
                        Label(daylight ? "地面白昼" : "地面夜晚", systemImage: daylight ? "sun.max" : "moon.stars")
                    }
                    .font(.subheadline.monospacedDigit())
                } else if let track = frame.track, let first = track.samples.first {
                    let index = track.index(at: frame.date)
                    let next = index < track.samples.count ? track.samples[index] : first
                    Text("此时刻无可用星历").font(.subheadline).foregroundStyle(DS.Palette.warning)
                    Button(index < track.samples.count ? "跳到下一采样点" : "回到首个采样点") {
                        playing = false
                        clock.seek(next.date)
                        following = true
                    }
                } else {
                    Text("计划与星历未精确匹配，请手动选星。").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }.font(.subheadline).frame(minHeight: 44)
        if frame.focus == nil {
            Label("当前卫星在此时刻无星历，请展开详情核对。", systemImage: "clock.badge.exclamationmark")
                .font(.footnote).foregroundStyle(DS.Palette.warning)
        }
    }

    private func satellitePicker(_ frame: DutyGlobeFrame) -> some View {
        let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Button { open(.fleet) } label: {
                HStack(spacing: 8) {
                    Text("🛰️").font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(frame.track?.name ?? "选择卫星").font(.subheadline.weight(.semibold))
                            .lineLimit(2).foregroundStyle(DS.Palette.textPrimary)
                        Text("地图 \(activeFleet.display.count) 颗 · 计算 \(activeFleet.analysis.count) 颗")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel("\(frame.track?.name ?? "选择卫星")，地图 \(activeFleet.display.count) 颗，计算 \(activeFleet.analysis.count) 颗")
            .accessibilityIdentifier("duty.fleet.open")
            if let point = frame.focus {
                VStack(alignment: .trailing,spacing: 3) {
                    Text(String(format:"%.1f km",point.altitude)).font(.subheadline.weight(.semibold))
                    if let track = frame.track, let speed = DutyWorldNavigation.groundSpeed(track:track,at:frame.date) {
                        Text(String(format:"地速 %.2f km/s",speed)).font(.caption).foregroundStyle(.secondary)
                    }
                }.monospacedDigit().fixedSize(horizontal:true,vertical:false)
            }
        }
    }

    private var visibleWindows: [DutyGlobeAccess.Window] {
        lastResult?.report.windows(for:selected,at:target) ?? []
    }

    private var focusedWindow: DutyGlobeAccess.Window? {
        DutyGlobeAccess.Report.focused(visibleWindows,time:clock.date)
    }

    private func timeline(_ frame: DutyGlobeFrame, full: Bool) -> some View {
        DutyOrbitTimeline(clock: $clock, playing: $playing, speed: $speed, fineStep: $fineStep,
                          details: $showingTimeline, reverse: $reverse, fullscreen: full, track: frame.track,
                          displayTime: $displayTime, windows: visibleWindows,
                          toggle: togglePlayback)
            .id(sceneRevision)
    }

    private var transport: some View {
        let hasImport = !demo && imported != nil
        let panel = DutyGlobeTransport(clock:$clock,playing:$playing,speed:$speed,reverse:$reverse,displayTime:$displayTime,
                                       toggle:togglePlayback, interval: data.interval, hasImport: hasImport) {
            clearImport()
        }
        return panel.frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func clearTarget() {
        closeReplay()
        target = nil
        layers.camera = .free
        following = true
        center(nil)
    }

    private func closeReplay() {
        playing = false
        if replay != nil && (layers.camera == .payload || layers.camera == .sensor) {
            aim(.site)
        }
        layers.useAttitude = false
        replay = nil
    }

    private func aim(_ camera: DutyOrbitLayers.Camera) {
        layers.camera = camera
        following = camera == .chase || camera == .nadir || camera == .sensor
        let ground = camera == .site || camera == .observer
        center(ground ? target?.point : data.tracks.first(where: { $0.id == selected })?.position(at: clock.date))
    }

    private func fleetBinding(_ path: WritableKeyPath<DutyOrbitSelection, Bool>) -> Binding<Bool> {
        Binding(get: { activeFleet[keyPath: path] }, set: { value in
            var next = activeFleet
            next[keyPath: path] = value
            fleet = next
        })
    }

    private func center(_ point: DutyGlobe.Point?) {
        cameraTarget = point
        cameraRevision &+= 1
    }

    private func select(_ name: String) {
        closeReplay()
        trayOpen = false
        selected = name
        following = target == nil
        center(target?.point)
    }

    private func switchSource(demo next: Bool) {
        closeReplay()
        layers.camera = .free
        survey = DutyOrbitSurvey()
        reverse = false
        playBounds = nil
        layers.terrain = nil
        showingTimeline = false
        showingDetails = false
        demo = next
        fleet = nil
        target = nil
        lastResult = nil
        mapVisible = false
        allowTiles = false
        mapCamera = .init()
        mapViewport = .init()
        let now = Date()
        if next {
            data = .demo(epoch: now)
        } else {
            data = (imported ?? .init(tracks: [], stations: [])).addingStations(useLocal ? pins : [])
        }
        let interval = data.interval
        clock.restart(at: reviewDate ?? (interval?.contains(now) == false ? interval?.lowerBound ?? now : now))
        selected = data.tracks.first(where: { $0.position(at: clock.date) != nil })?.name ?? data.tracks.first?.name ?? ""
        following = !data.tracks.isEmpty
        trayOpen = data.tracks.isEmpty
        sceneRevision &+= 1
        center(data.stations.first?.point)
    }

    private func install(_ next: DutyGlobe.Dataset, generated: DutyOrbitTool? = nil, epochs: [String: Date] = [:]) {
        guard !AppAccountManager.shared.isExternalRestricted, !AppStore.isDemo || generated == .elements else { return }
        // Reuse only real, session-local CSV stations, never the three demo pins.
        let retainedPoint = !demo && !sampleFile ? target : nil
        let previous = !sampleFile ? imported?.stations ?? [] : []
        imported = generated == nil ? next : next.addingStations(previous)
        generatedBy = generated
        self.epochs = epochs
        switchSource(demo: false)
        defer { if let retainedPoint, !sampleFile { focusOn(retainedPoint) } }
        if let reviewDate {
            clock.restart(at: reviewDate)
            let match = data.tracks.first { $0.position(at: reviewDate) != nil }
            selected = match?.id ?? data.tracks.first?.id ?? ""
            center(match?.position(at: reviewDate))
        } else if generated != nil, let first = next.interval?.lowerBound {
            clock.restart(at: first)
            center(next.tracks.first?.position(at: first))
        }
    }

    private func clearImport() {
        imported = nil
        generatedBy = nil
        epochs.removeAll()
        switchSource(demo: AppStore.isDemo)
    }

    private func refreshPins() {
        guard useLocal else { return }
        let next: [DutyGlobe.Station] = store.settings.passPlanOperators.compactMap { rule in
            guard let id = rule.localMapReference, let value = DutyStationPinStore.read(id) else { return nil }
            return DutyGlobe.Station(name: rule.name, point: .init(latitude: value.latitude, longitude: value.longitude))
        }
        // Updating annotations is an ordinary frame change. Invalidating the
        // renderer's identity here used to rebuild it immediately after mount.
        guard !pins.elementsEqual(next,by:{ a,b in
            a.name == b.name && a.point.latitude == b.point.latitude &&
            a.point.longitude == b.point.longitude && a.point.altitude == b.point.altitude
        }) else { return }
        pins = next
        let newData = (imported ?? .init(tracks: [], stations: [])).addingStations(next)
        if data.stations.isEmpty, data.tracks.isEmpty { center(newData.stations.first?.point) }
        data = newData
    }

    private func loadLocal() async {
        guard useLocal, !AppAccountManager.shared.isExternalRestricted else {
            pins = []
            passes = nil
            loadedStamp = nil
            return
        }
        refreshPins()
        guard reviewDate == nil else { return }
        let now = Date(), calendar = Calendar.app
        guard let batch = DutyExecutionSource.active(store, now: now) else {
            passes = nil
            loadedStamp = nil
            return
        }
        let result = await Task.detached(priority: .utility) { batch.parsed(at: now, calendar: calendar) }.value
        guard !Task.isCancelled, !AppAccountManager.shared.isExternalRestricted, useLocal,
              planStamp == batch.stamp else { return }
        passes = result
        history = batch.restored
        loadedStamp = batch.stamp
    }

    private func load(_ url: URL) async {
        defer { if pending == url { pending = nil } }
        guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted else { return }
        let eop = orientation
        let worker = Task.detached(priority: .userInitiated) { try DutyGlobeCSV.read(url, orientation: eop) }
        do {
            let dataset = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, !AppAccountManager.shared.isExternalRestricted else { return }
            install(dataset)
        } catch where Task.isCancelled {
            return
        } catch let problem as DutyGlobeCSV.Problem {
            failure = problem.message
        } catch {
            failure = "无法读取文件，请先在「文件」中确认已下载并可打开。"
        }
    }

    private func togglePlayback() {
        if playing { playing = false; return }
        let bounds: ClosedRange<Date>
        if let replay {
            bounds = replay.interval
        } else if let track = data.tracks.first(where: { $0.id == selected }), track.simulation == nil {
            let segments = track.orbitIntervals.filter { $0.upperBound > $0.lowerBound }
            guard let first = segments.first, let last = segments.last else {
                failure = "缺少连续轨迹，无法播放。"
                return
            }
            if let segment = segments.first(where: { $0.contains(clock.date) }) {
                bounds = segment
            } else if clock.date <= first.lowerBound || clock.date >= last.upperBound {
                bounds = reverse ? last : first
            } else {
                failure = "当前时刻位于星历缺口，请在时间控制中选择上一段或下一段。"
                return
            }
        } else {
            if reverse && clock.date == clock.start {
                let date = clock.date
                clock.restart(at: date.addingTimeInterval(-clock.horizon.duration))
                clock.seek(date)
            }
            bounds = clock.start...clock.end
        }
        let start = DutyWorldNavigation.prepare(clock.date,reverse:reverse,range:bounds,
                                                reset:replay?.candidate.instant == clock.date)
        if reverse && (start <= clock.start || start > clock.end) {
            clock.restart(at:max(bounds.lowerBound,start.addingTimeInterval(-clock.horizon.duration)))
        } else if !reverse && start >= clock.end {
            clock.restart(at:start)
        }
        clock.seek(start)
        playBounds = max(clock.start,bounds.lowerBound)...min(clock.end,bounds.upperBound)
        playing = true
    }

    private func playback() async {
        var last = ProcessInfo.processInfo.systemUptime
        while playing && !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: reduceMotion ? 500_000_000 : 80_000_000) }
            catch { return }
            guard !Task.isCancelled, playing, phase == .active else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = min(1, max(0, now - last))
            guard let range = playBounds, range.contains(clock.date) else { playing = false; return }
            let (date,continuing) = DutyWorldNavigation.elapsed(clock.date,elapsed,
                rate:replay == nil ? speed : replaySpeed,reverse:reverse,range:range)
            clock.seek(date)
            if !continuing { playing = false }
            last = now
        }
    }
}

extension View {
    @ViewBuilder func orbitPageSize(_ roomy: Bool) -> some View {
        if #available(iOS 18.0, *), roomy {
            presentationSizing(.page)
        } else {
            self
        }
    }
}
