import SwiftUI
import UniformTypeIdentifiers

/// Duty-only entry point. Removing the view or changing identity discards imported data.
@MainActor
struct DutyGlobeView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if account.isExternalRestricted {
                Label("请使用值班账号查看", systemImage: "lock")
            } else {
                DutyGlobeExplorer()
                    .id("\(store.role.rawValue)-\(store.dutyAdminLoginID?.uuidString ?? "")-\(DutyPlannerDrafts.scope(store) ?? "")")
                    .privacySensitive()
                    .overlay { if phase == .background { DS.Palette.background.ignoresSafeArea() } }
            }
        }
        .appBackground()
        .navigationTitle("三维地球")
        .navigationBarTitleDisplayMode(.inline)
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
    @State private var demo = true
    @State private var data = DutyGlobe.Dataset.demo(epoch: Date())
    @State private var imported: DutyGlobe.Dataset?
    @State private var selected = "模拟星 01"
    @State private var clock = DutyGlobe.Clock(at: Date())
    @State private var following = true
    @State private var minimum = 10.0
    @State private var cameraTarget: DutyGlobe.Point?
    @State private var cameraRevision = 0
    @State private var sceneRevision = 0
    @State private var playing = false
    @State private var speed = 60
    @State private var showingHelp = false
    @State private var picking = false
    @State private var pending: URL?
    @State private var failure: String?
    @State private var pins: [DutyGlobe.Station] = []
    @State private var passes: DutyPlanner.Passes?
    @State private var history = false
    @State private var loadedStamp: String?

    private var sampleFile: Bool {
        guard let imported else { return false }
        return !imported.tracks.isEmpty && imported.tracks.allSatisfy { $0.name.hasPrefix("模拟星") }
    }
    private var useLocal: Bool { !demo && !sampleFile && !AppStore.isDemo }
    private var wide: Bool { width == .regular && !textSize.isAccessibilitySize }
    private var planStamp: String {
        guard useLocal else { return "" }
        return DutyExecutionSource.active(store, now: Date())?.stamp ?? "none"
    }
    private var source: String {
        if demo { return "模拟数据" }
        if sampleFile { return "示例导入" }
        return imported == nil ? "本机站点" : "本机星历"
    }

    var body: some View {
        let frame = DutyGlobeFrame(data: data, name: selected, date: clock.date, minimum: minimum)
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    sourceBar.id("start")
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.m)) :
                        AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.m))
                    layout {
                        globe(frame)
                        transport
                    }
                    if useLocal || !frame.contacts.isEmpty {
                        DutyGlobeStations(frame: frame, minimum: $minimum, local: useLocal) { point in
                            following = false
                            center(point)
                            reader.scrollTo("start", anchor: .top)
                        }
                    }
                    if useLocal {
                        localPlans(reader)
                    }
                    Text("离线推演 · 仅供参考，轨道高度按显示范围缩放。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(DS.Space.m)
                .frame(maxWidth: wide ? 1_180 : DS.readableWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { playing = false; showingHelp = true } label: {
                    Label("使用说明和示例", systemImage: "questionmark.circle")
                }
            }
        }
        .sheet(isPresented: $showingHelp) { DutyGlobeHelp(source: source) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): pending = url
            case .failure: failure = "无法打开所选文件，请重试。"
            }
        }
        .alert("导入失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("知道了") { failure = nil }
        } message: { Text(failure ?? "") }
        .task(id: pending) { if let pending { await load(pending) } }
        .task(id: playing) { if playing { await playback() } }
        .task(id: planStamp) { await loadLocal() }
        .onChange(of: store.settings.passPlanOperators) { _ in
            if useLocal { refreshPins() }
        }
        .onChange(of: phase) { if $0 != .active { playing = false } }
        .onDisappear { playing = false }
    }

    private func localPlans(_ reader: ScrollViewProxy) -> some View {
        TimelineView(.everyMinute) { context in
            let now = max(context.date, Date())
            if let batch = DutyExecutionSource.active(store, now: now) {
                if loadedStamp == batch.stamp, let passes,
                   DutyExecution.eligible(importedAt: passes.batchDate, now: now) {
                    DutyGlobePlans(passes: passes, history: history, now: now, tracks: data.tracks) { pass, track in
                        guard DutyExecutionSource.active(store, now: Date())?.stamp == batch.stamp else { return }
                        playing = false
                        selected = track?.id ?? ""
                        following = true
                        clock.seek(pass.start)
                        center(track?.position(at: pass.start))
                        reader.scrollTo("start", anchor: .top)
                    }
                    .id(batch.stamp)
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

    private var sourceBar: some View {
        let stack = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return stack {
            if !AppStore.isDemo {
                Picker("数据源", selection: Binding(get: { demo }, set: { switchSource(demo: $0) })) {
                    Text("模拟").tag(true)
                    Text("本机").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)
                .disabled(pending != nil)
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
                Label("演示模式 · 仅使用模拟数据", systemImage: "play.rectangle")
            }
        }
    }

    private func globe(_ frame: DutyGlobeFrame) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DutyGlobeCanvas(frame: frame, following: $following, center: cameraTarget,
                            centerRevision: cameraRevision, select: select)
                .id(sceneRevision)
                .frame(maxWidth: .infinity)
                .frame(height: wide ? 360 : 300)
                .overlay(alignment: .topLeading) {
                    Text(source).font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.5), in: Capsule()).padding(12)
                        .accessibilityIdentifier(demo ? "duty.globe.demo" : "duty.globe.local")
                }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        following = !following && frame.focus != nil
                        center(frame.focus ?? frame.contacts.first?.station.point)
                    } label: {
                        Image(systemName: following && frame.focus != nil ? "location.fill" : "scope")
                            .foregroundStyle(.white).frame(width: 44, height: 44)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .accessibilityLabel(following && frame.focus != nil ? "停止跟随" : "回到目标")
                    .padding(10)
                }
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                if data.tracks.isEmpty {
                    Text("尚未载入卫星轨迹").font(.headline)
                    Button("查看格式并下载示例") { playing = false; showingHelp = true }
                        .frame(minHeight: 44)
                } else {
                    satellitePicker(frame)
                    if let position = frame.focus {
                        let daylight = position.normal.dot(frame.sunlight.normal) > 0
                        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                        layout {
                            Text(String(format: "%.2f°%@  %.2f°%@", abs(position.latitude), position.latitude < 0 ? "S" : "N",
                                        abs(position.longitude), position.longitude < 0 ? "W" : "E"))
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
            }
            .padding(DS.Space.m)
        }
        .background(DS.Palette.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous))
    }

    private func satellitePicker(_ frame: DutyGlobeFrame) -> some View {
        HStack(spacing: DS.Space.xs) {
            Menu {
                ForEach(data.tracks) { track in
                    Button { select(track.name) } label: {
                        if track.name == selected { Label(track.name, systemImage: "checkmark") }
                        else { Text(track.name) }
                    }
                }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "circle.fill").foregroundStyle(DS.Palette.warning).font(.caption)
                    Text(frame.track?.name ?? "选择卫星").font(.headline).lineLimit(2)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
            if let point = frame.focus {
                Text("\(Int(point.altitude.rounded())) km").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private var transport: some View {
        let hasImport = !demo && imported != nil
        let panel = DutyGlobeTransport(clock: $clock, playing: $playing, speed: $speed,
                                       interval: data.interval, hasImport: hasImport) {
            clearImport()
        }
        return panel.frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func center(_ point: DutyGlobe.Point?) {
        cameraTarget = point
        cameraRevision &+= 1
    }

    private func select(_ name: String) {
        selected = name
        following = true
        center(nil)
    }

    private func switchSource(demo next: Bool) {
        playing = false
        demo = next
        let now = Date()
        if next {
            data = .demo(epoch: now)
        } else {
            data = (imported ?? .init(tracks: [], stations: [])).addingStations(useLocal ? pins : [])
        }
        let interval = data.interval
        clock.restart(at: interval?.contains(now) == false ? interval?.lowerBound ?? now : now)
        selected = data.tracks.first(where: { $0.position(at: clock.date) != nil })?.name ?? data.tracks.first?.name ?? ""
        following = !data.tracks.isEmpty
        sceneRevision &+= 1
        center(data.stations.first?.point)
    }

    private func clearImport() {
        imported = nil
        switchSource(demo: false)
    }

    private func refreshPins() {
        guard useLocal else { return }
        pins = store.settings.passPlanOperators.compactMap { rule in
            guard let id = rule.localMapReference, let value = DutyStationPinStore.read(id) else { return nil }
            return DutyGlobe.Station(name: rule.name, point: .init(latitude: value.latitude, longitude: value.longitude))
        }
        let newData = (imported ?? .init(tracks: [], stations: [])).addingStations(pins)
        if data.stations.isEmpty, data.tracks.isEmpty { center(newData.stations.first?.point) }
        data = newData
        sceneRevision &+= 1
    }

    private func loadLocal() async {
        guard useLocal, !AppAccountManager.shared.isExternalRestricted else {
            pins = []
            passes = nil
            loadedStamp = nil
            return
        }
        refreshPins()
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
        let worker = Task.detached(priority: .userInitiated) { try DutyGlobeCSV.read(url) }
        do {
            let dataset = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, !AppAccountManager.shared.isExternalRestricted else { return }
            imported = dataset
            switchSource(demo: false)
        } catch where Task.isCancelled {
            return
        } catch let problem as DutyGlobeCSV.Problem {
            failure = problem.message
        } catch {
            failure = "无法读取文件，请先在「文件」中确认已下载并可打开。"
        }
    }

    private func playback() async {
        var last = ProcessInfo.processInfo.systemUptime
        while playing && !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: reduceMotion ? 500_000_000 : 80_000_000) }
            catch { return }
            guard !Task.isCancelled, playing, phase == .active else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let seconds = min(1, max(0, now - last)) * Double(speed)
            if !clock.advance(seconds: seconds, until: data.interval?.upperBound) { playing = false }
            last = now
        }
    }
}
