import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct DutyOrbitCatalog: View {
    typealias Entry = DutySatelliteCatalog.Entry
    typealias Snapshot = DutySatelliteCatalog.Snapshot
    typealias Origin = DutySatelliteCatalog.Origin
    @Binding var orientation: DutyPrecision.Table?
    let online: Bool
    let stations: [DutyGlobe.Station]
    let target: DutyGlobe.Station?
    let apply: (DutyGlobe.Dataset, [String: Date], Origin) -> Void
    @State private var origin: Origin
    @State private var cached = false
    @State private var pausedUntil: Date?

    init(online: Bool, orientation: Binding<DutyPrecision.Table?> = .constant(nil),
         stations: [DutyGlobe.Station] = [], target: DutyGlobe.Station? = nil,
         apply: @escaping (DutyGlobe.Dataset, [String: Date], Origin) -> Void) {
        _orientation = orientation
        self.stations = stations
        self.target = target
        self.online = online
        self.apply = apply
        _origin = State(initialValue: online ? .celesTrak : .local)
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks
    @State private var data: Snapshot?
    @State private var comparison: String?
    @State private var selected = Set<String>()
    @State private var search = ""
    @State private var start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970 / 60) * 60)
    @State private var loading = false
    @State private var failed: String?
    @State private var update = 0
    @State private var processing = false
    @State private var importing = false
    @State private var pending: URL?
    @State private var failure: String?
    @State private var paste: String?
    @State private var detail: Entry?
    @State private var versions = [DutyJilin.Version]()
    @State private var view: DutyJilin.Snapshot?
    @State private var filter = DutyJilinFilter()
    @State private var showingCoverage = false
    @State private var savedStart: Date?
    @State private var viewingHistory = false
    @State private var fileIsMetadata = false
    @State private var profiles = [String:DutyJilin.Profile]()

    private var entries: [Entry] { data?.items ?? [] }
    private var filtered: [Entry] {
        filter.apply(entries.filter { entry in
            entry.matches(search) || entry.internationalID?.localizedCaseInsensitiveContains(search) == true
                || profiles[entry.id]?.alias.localizedCaseInsensitiveContains(search) == true
        },start:start,view:view)
    }
    private var reference: String {
        "\(origin.rawValue) \(data?.received.timeIntervalSince1970 ?? 0) \(start.timeIntervalSince1970) \(orientation?.identity.uuidString ?? "")"
    }
    private var chosen: [Entry] { entries.filter { selected.contains($0.id) } }
    private var invalidSelection: Bool { chosen.contains { !$0.eligible(start) } || selected.count > 256 }
    private var isPublic: Bool { origin != .local }

    var body: some View {
        NavigationStack {
            List {
                if online { sourcePicker }
                if let data {
                    DutyJilinHeader(data:data,time:start,view:view)
                }
                if isPublic { source }
                if !isPublic || (failed != nil && data == nil) { localImport }
                if let data {
                    if isPublic { history(data) }
                    controls(data)
                    DutyJilinFilterBar(filter:$filter,entries:entries,view:view)
                    let list = filtered
                    if list.isEmpty { Text("没有匹配的卫星，试试 NORAD 编号。") }
                    if isPublic && bookmarks.enabled {
                        group(list.filter { !$0.provisional && bookmarks.contains("norad." + $0.id) }, title: "常用卫星")
                    }
                    group(list.filter { !$0.provisional && (!isPublic || !bookmarks.contains("norad." + $0.id)) }, title: isPublic ? "吉林一号" : "文件内卫星")
                    group(list.filter(\.provisional), title: "待核对 · 仅有临时名称")
                }
                if origin == .satNOGS { attribution }
            }
            .appList()
            .disabled(processing)
            .searchable(text: $search, prompt: "名称、中文或 NORAD 编号")
            .navigationTitle(isPublic ? "吉林一号星座中心" : "导入轨道根数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if data != nil {
                    Button { processing.toggle() } label: {
                        HStack {
                            if processing { ProgressView().tint(.white) }
                            Text(processing ? "计算中 · 点此取消" : selected.isEmpty ? "请先选择卫星" : "载入 \(selected.count) 颗 · 24 小时")
                        }.font(.headline).frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("duty.catalog.apply")
                    .disabled(!processing && (selected.isEmpty || loading || invalidSelection))
                    .padding(.horizontal).padding(.vertical, 8).background(.ultraThinMaterial)
                }
            }
        }
        .task(id: update) { if isPublic { await refresh() } }
        .task(id:reference) {
            view = nil
            guard let data else { return }
            filter.plane = 0
            let rows = data.items, epoch = start, table = orientation
            let task = Task.detached(priority:.userInitiated) { try DutyJilin.snapshot(rows,at:epoch,table:table) }
            let snapshot = try? await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
            guard !Task.isCancelled else { return }
            view = snapshot
        }
        .task(id: pending) { if let pending { await readFile(pending) } }
        .task(id: paste) { if let paste { await loadLocal(Data(paste.utf8.prefix(DutySatelliteCatalog.maximumBytes + 1))); self.paste = nil } }
        .task(id: processing) { if processing { await generate() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) {
            if case let .success(url) = $0 { pending = url }
            else { failure = "无法打开文件，请先确认文件已下载。" }
        }
        .alert("根数未载入", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("知道了") { failure = nil }
        } message: { Text(failure ?? "") }
        .sheet(isPresented:$showingCoverage) {
            DutyJilinHeatmap(entries:chosen,start:start,orientation:orientation,origin:origin)
        }
        .sheet(item: $detail) { item in
            NavigationStack {
                List {
                    if let data { comparisonLink(data, only:item) }
                    DutyJilinProfile(item:item,profile:profiles[item.id],entries:entries,view:view,
                                     versions:versions,time:start,table:orientation,
                                     stations:target.map { [$0]+stations } ?? stations,isPublic:isPublic)
                    if let converted = item.convertedTLE {
                        Section("两行码 · 由 OMM 转换") {
                            Text(converted).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    } else if item.format == "OMM CSV" {
                        Text("此记录无法完整写入传统两行码，使用下方 OMM 原文。").font(.footnote)
                    }
                    Section(item.format + " 原文") {
                        Text(item.original).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    if origin == .satNOGS { attribution }

                }.appList().navigationTitle("卫星档案").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { detail = nil } } }
            }
        }
        .privacySensitive()
    }

    private var sourcePicker: some View {
        Picker("根数来源", selection: Binding(get: { origin }, set: { change($0) })) {
            Text("CelesTrak").tag(Origin.celesTrak)
            Text("SatNOGS").tag(Origin.satNOGS)
            Text("本机").tag(Origin.local)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("duty.catalog.source")
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
    }

    private func change(_ next: Origin) {
        guard next != origin else { return }
        resetHistory()
        versions = []
        profiles = [:]
        filter = .init()
        data = nil
        comparison = nil
        selected.removeAll()
        failed = nil
        loading = false
        pausedUntil = nil
        search = ""
        origin = next
        update += 1
    }

    private var localImport: some View {
        Section {
            Button { fileIsMetadata = false; importing = true } label: {
                Label("导入 TLE 或 OMM CSV", systemImage: "doc.badge.plus")
            }.accessibilityIdentifier("duty.catalog.import")
            PasteButton(payloadType: String.self) { values in paste = values.first }
                .accessibilityIdentifier("duty.catalog.paste")
        } footer: {
            Text("支持多组两行码，也可导入带表头的 GP CSV。文件和粘贴内容仅在本机处理。")
        }
    }

    @ViewBuilder private var attribution: some View {
        Section {
            if let about = URL(string: "https://db.satnogs.org/about/"),
               let terms = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/") {
                Link("SatNOGS DB · 来源与说明", destination: about)
                Link("CC BY-SA 4.0 · 许可", destination: terms)
            }
        } footer: {
            Text("仅筛选吉林一号并翻译名称，保留两行根数原文。目录覆盖部分卫星。")
        }
    }

    @ViewBuilder private var source: some View {
        Section {
            if loading { ProgressView("查询 " + origin.rawValue) }
            if let failed {
                Label(failed, systemImage: "exclamationmark.triangle").font(.subheadline)
                    .foregroundStyle(DS.Palette.warning)
                Button(origin == .celesTrak ? "改用 SatNOGS · 部分卫星" : "返回 CelesTrak") {
                    change(origin == .celesTrak ? .satNOGS : .celesTrak)
                }.accessibilityIdentifier("duty.catalog.switch")
            }
            if let data {
                VStack(alignment: .leading, spacing: 6) {
                    Label(viewingHistory ? "历史快照" : cached ? "上次成功的目录" : "已获取公开目录", systemImage: cached || viewingHistory ? "clock" : "checkmark.circle")
                        .font(.subheadline.weight(.semibold))
                    Text(origin.rawValue + " · " + data.received.formatted(date: .abbreviated, time: .standard))
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }.accessibilityIdentifier("duty.catalog.timestamp")
            }
            if !loading, !viewingHistory, failed != nil || cached {
                TimelineView(.everyMinute) { context in
                    let next = pausedUntil ?? data?.received.addingTimeInterval(DutySatelliteCatalog.refreshInterval)
                    if let next, next > context.date {
                        Text("可刷新时间 · " + next.formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Button("重新查询") { update += 1 }.accessibilityIdentifier("duty.catalog.retry")
                    }
                }
            }
        } footer: {
            Text(origin == .celesTrak
                ? "主源使用 OMM CSV，支持六位编号。两小时内复用缓存。若连接失败，可手动切换 SatNOGS 查看两行码。"
                : "SatNOGS 提供部分卫星两行码，根数每两小时最多下载一次。搜索和筛选均在本机。")
        }
    }

    private func resetHistory() {
        if let savedStart { start = savedStart }
        savedStart = nil
        viewingHistory = false
    }

    @ViewBuilder private func history(_ snapshot: Snapshot) -> some View {
        Section {
            if versions.count > 1 {
                Picker("目录回放",selection:Binding(get:{ snapshot.received }, set:{ date in
                    guard let version = versions.first(where:{ $0.id == date }) else { return }
                    if date == versions.first?.id { resetHistory() }
                    else {
                        if !viewingHistory { savedStart = start }
                        viewingHistory = true
                        start = date
                    }
                    data = version.snapshot
                    selected.formIntersection(version.snapshot.items.map(\.id))
                })) {
                    ForEach(versions) { item in
                        Text(item.id == versions.first?.id ? "最新目录" : item.id.formatted(date:.abbreviated,time:.standard)).tag(item.id)
                    }
                }.disabled(loading).accessibilityIdentifier("duty.catalog.history")
            }
            DisclosureGroup(profiles.isEmpty ? "补充卫星档案" : "已匹配 \(profiles.count) 份档案") {
                Text("本机 CSV 表头").font(.caption)
                Text(DutyJilin.Profile.header).font(.caption.monospaced()).textSelection(.enabled)
                Text("每行一个 NORAD 编号。发射日期用 YYYY-MM-DD，可留空。仅本次使用。").font(.footnote)
                Button("导入档案") { fileIsMetadata = true; importing = true }.disabled(loading)
            }
        } footer: {
            if versions.count < 2 { Text("有新根数后可回放旧目录。本机最多保留 12 份历史快照。") }
        }
    }

    private func comparisonLink(_ snapshot: Snapshot, only entry: Entry? = nil) -> some View {
        DutyEphemerisChangeLink(current:snapshot,versions:versions,origin:origin,
                                selection:entry.map { Set([$0.id]) } ?? selected,
                                initialStart:start,stations:target.map { [$0]+stations } ?? stations,
                                table:orientation,single:entry != nil)
            .disabled(loading)
    }

    private func controls(_ snapshot: Snapshot) -> some View {
        Section {
            DatePicker("预报起点", selection: $start)
            DutyPrecisionButton(table: $orientation)
            if isPublic, !viewingHistory, let comparison {
                Label(comparison, systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            comparisonLink(snapshot)
            Button { showingCoverage = true } label: {
                Label("全球覆盖与重访 · \(selected.count) 颗",systemImage:"globe.asia.australia.fill")
            }.disabled(loading || selected.isEmpty || invalidSelection).accessibilityIdentifier("duty.catalog.coverage")
            if invalidSelection {
                Text(selected.count > 256 ? "最多选择 256 颗卫星。" : "所选根数已超出范围，请调整起点或取消选择。")
                    .foregroundStyle(DS.Palette.warning)
            }
            if snapshot.rejected > 0 { Text("未识别或校验失败 \(snapshot.rejected) 项").foregroundStyle(DS.Palette.warning) }
            let available = filtered.filter { !$0.provisional && $0.eligible(start) }
            Button("选择筛选内可用的已命名卫星（\(available.count)）") {
                selected = Set(available.map(\.id))
            }.disabled(available.isEmpty || available.count > 256)
            if !selected.isEmpty { Button("清空选择") { selected.removeAll() } }
        } footer: {
            Text("本机时间。使用 SGP4 预报近地轨道，距离根数历元越远误差越大。仅允许历元前后 7 天内的完整 24 小时时段。")
        }
    }

    @ViewBuilder private func group(_ items: [Entry], title: String) -> some View {
        if !items.isEmpty {
            Section(title + " · \(items.count)") {
                ForEach(items) { item in
                    HStack {
                        Button {
                            if !selected.insert(item.id).inserted { selected.remove(item.id) }
                        } label: {
                            HStack {
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(DS.Palette.accent)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(profiles[item.id]?.alias ?? item.display).font(.headline)
                                    let plane = view?.groups[item.id].map { " · 估计组 \($0)" } ?? ""
                                    Text(String(format:"%.1f km · %.2f°",item.meanAltitudeKM,item.model.catalogAngles.inc)+plane)
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text("NORAD " + item.id + "  ·  " + item.epoch.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    if !item.eligible(start) { Text("超出历元范围").font(.caption).foregroundStyle(DS.Palette.warning) }
                                }
                                Spacer(minLength: 0)
                            }.frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .disabled(!item.eligible(start) && !selected.contains(item.id))
                            .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
                            .accessibilityIdentifier("duty.catalog.satellite." + item.id)
                        if isPublic && !item.provisional {
                            DutyOrbitStar(id: "norad." + item.id, name: item.display)
                        }
                        Button { detail = item } label: { Image(systemName: "info.circle").frame(width: 44, height: 44) }
                            .buttonStyle(.borderless).accessibilityLabel("查看 " + item.id + " 根数")
                    }
                }
            }
        }
    }

    private func refresh() async {
        let revision = update, feed = origin
        loading = true
        failed = nil
        pausedUntil = nil
        defer { if revision == update { loading = false } }
        let previous = await DutyJilinSource.shared.stored(feed)
        guard !Task.isCancelled, revision == update else { return }
        data = previous
        cached = true
        do {
            let result = try await DutyJilinSource.shared.fetch(feed)
            guard !Task.isCancelled, revision == update else { return }
            cached = result.received == previous?.received
            if !cached, let previous {
                let old = Dictionary(previous.items.map { ($0.id, $0.epoch) }, uniquingKeysWith: max)
                let newer = result.items.filter { entry in old[entry.id].map { $0 < entry.epoch } ?? false }.count
                let added = result.items.filter { old[$0.id] == nil }.count
                let absent = Set(old.keys).subtracting(result.items.map(\.id)).count
                comparison = "历元更新 \(newer) 颗 · 新增 \(added) 颗 · 本次缺少 \(absent) 颗"
            }
            data = result
            selected.formIntersection(result.items.map(\.id))
        } catch let pause as DutyJilinSource.Pause {
            guard !Task.isCancelled, revision == update else { return }
            failed = pause.localizedDescription
            pausedUntil = pause.until
        } catch {
            guard !Task.isCancelled, revision == update else { return }
            failed = (error as? DutySatelliteCatalog.Issue ?? .offline).localizedDescription
        }
        let snapshots = await DutyJilinSource.shared.versions(feed)
        guard !Task.isCancelled, revision == update else { return }
        versions = snapshots
    }

    nonisolated static func readBytes(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {
            throw DutySatelliteCatalog.Issue.invalid
        }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        return try handle.read(upToCount:DutySatelliteCatalog.maximumBytes + 1) ?? Data()
    }

    private func readFile(_ url: URL) async {
        defer { pending = nil }
        do {
            let bytes = try await Task.detached(priority: .userInitiated) {
                try Self.readBytes(url)
            }.value
            guard !Task.isCancelled else { return }
            if fileIsMetadata {
                do { profiles = try DutyJilin.Profile.parse(bytes,entries:entries) }
                catch { failure = error.localizedDescription }
            } else { await loadLocal(bytes) }
        } catch { if !Task.isCancelled { failure = "请检查所选根数文件是否可读。" } }
    }

    private func loadLocal(_ bytes: Data) async {
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try DutySatelliteCatalog.parse(bytes, publicOnly: false, received: Date())
            }.value
            guard !Task.isCancelled else { return }
            change(.local)
            filter = .init()
            search = ""
            data = result
            selected = result.items.count == 1 ? [result.items[0].id] : []
            if let first = result.items.first, result.items.count == 1, !first.eligible(start) { start = first.epoch }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func generate() async {
        defer { processing = false }
        let group = chosen, date = start, eop = orientation
        let task = Task.detached(priority: .userInitiated) { try DutySatelliteCatalog.forecast(group, from: date, orientation: eop) }
        do {
            let dataset = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard !Task.isCancelled else { return }
            apply(dataset, Dictionary(uniqueKeysWithValues: group.map { ($0.id, $0.epoch) }), origin)
            dismiss()
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
