import SwiftUI
import UniformTypeIdentifiers

private final class OrbitNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// This cache contains only the response to a fixed public GET. Selections,
/// local TLEs, station names, coordinates and time ranges never enter it.
private actor DutyJilinSource {
    static let shared = DutyJilinSource()
    private var cached: DutySatelliteCatalog.Snapshot?
    private var retryAfter = Date.distantPast
    private var file: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("DutyJilinPublic-v1.tle")
    }

    func stored() -> DutySatelliteCatalog.Snapshot? {
        if let cached { return cached }
        guard let file, let info = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = info.contentModificationDate, date <= Date(),
              let count = info.fileSize, count <= DutySatelliteCatalog.maximumBytes,
              let bytes = try? Data(contentsOf: file) else { return nil }
        cached = try? DutySatelliteCatalog.parse(bytes, publicOnly: true, received: date)
        return cached
    }

    func fetch() async throws -> DutySatelliteCatalog.Snapshot {
        if let cache = stored(), cache.fresh(at: Date()) { return cache }
        guard Date() >= retryAfter, let url = URL(string: DutySatelliteCatalog.publicURL) else {
            throw DutySatelliteCatalog.Issue.limited
        }
        retryAfter = Date().addingTimeInterval(15)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: OrbitNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        request.setValue("DutyOrbitCatalog/1.0", forHTTPHeaderField: "User-Agent")
        let (stream, raw) = try await session.bytes(for: request)
        guard let http = raw as? HTTPURLResponse, http.url == url else { throw DutySatelliteCatalog.Issue.offline }
        if http.statusCode == 429 {
            retryAfter = Date().addingTimeInterval(DutySatelliteCatalog.refreshInterval)
            throw DutySatelliteCatalog.Issue.limited
        }
        guard http.statusCode == 200 else { throw DutySatelliteCatalog.Issue.offline }
        guard http.expectedContentLength <= DutySatelliteCatalog.maximumBytes else { throw DutySatelliteCatalog.Issue.oversize }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < DutySatelliteCatalog.maximumBytes else { throw DutySatelliteCatalog.Issue.oversize }
            bytes.append(byte)
        }
        let snapshot = try DutySatelliteCatalog.parse(bytes, publicOnly: true, received: Date())
        guard snapshot.items.contains(where: { !$0.provisional }) else { throw DutySatelliteCatalog.Issue.invalid }
        try Task.checkCancellation()
        cached = snapshot
        if let file { try? bytes.write(to: file, options: .atomic) }
        return snapshot
    }
}

@MainActor
struct DutyOrbitCatalog: View {
    typealias Entry = DutySatelliteCatalog.Entry
    typealias Snapshot = DutySatelliteCatalog.Snapshot
    let online: Bool
    let apply: (DutyGlobe.Dataset, [String: Date]) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks
    @State private var data: Snapshot?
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

    private var entries: [Entry] { data?.items ?? [] }
    private var filtered: [Entry] { entries.filter { $0.matches(search) } }
    private var chosen: [Entry] { entries.filter { selected.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if !online {
                    Section {
                        Button { importing = true } label: { Label("从文件导入 TLE", systemImage: "doc.badge.plus") }
                        PasteButton(payloadType: String.self) { values in paste = values.first }
                    } footer: {
                        Text("接受名称加两行根数，或直接粘贴 1、2 两行。多颗卫星可连续排列。仅在本机处理近地轨道。")
                    }
                }
                if online { source }
                if let data {
                    controls(data)
                    let list = filtered
                    if list.isEmpty { Text("没有匹配的卫星，试试 NORAD 编号。") }
                    if online && bookmarks.enabled {
                        group(list.filter { !$0.provisional && bookmarks.contains("norad." + $0.id) }, title: "常用卫星")
                    }
                    group(list.filter { !$0.provisional && (!online || !bookmarks.contains("norad." + $0.id)) }, title: online ? "吉林一号" : "文件内卫星")
                    group(list.filter(\.provisional), title: "待核对 · 仅有临时名称")
                }
            }
            .appList()
            .disabled(processing)
            .searchable(text: $search, prompt: "名称、中文或 NORAD 编号")
            .navigationTitle(online ? "吉林一号卫星" : "导入两行根数")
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
                    .disabled(selected.isEmpty || loading)
                    .padding(.horizontal).padding(.vertical, 8).background(.ultraThinMaterial)
                }
            }
        }
        .task(id: update) { if online { await refresh() } }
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
        .sheet(item: $detail) { item in
            NavigationStack {
                List {
                    Section {
                        Text(item.name).font(.headline)
                        LabeledContent("NORAD", value: item.id)
                        LabeledContent("历元 UTC", value: item.epoch.ISO8601Format())
                    }
                    Section("TLE 原文") {
                        Text(item.line1 + "\n" + item.line2).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                }.appList().navigationTitle("轨道根数").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { detail = nil } } }
            }
        }
        .privacySensitive()
    }

    private var source: some View {
        Section {
            if loading {
                ProgressView("查询 CelesTrak")
            }
            if let failed {
                Text(failed).foregroundStyle(DS.Palette.warning)
                Button("重新查询") { update += 1 }.disabled(loading)
            }
            if let data {
                Label(data.fresh(at: Date()) ? "CelesTrak · 公开目录" : "上次成功的公开目录", systemImage: "globe")
                    .font(.headline)
                Text("获取于 " + data.received.formatted(date: .abbreviated, time: .standard))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text("按 JILIN 查询，每两小时内复用公开结果。目录可能缺少别名或未公布的卫星。仅下载公开根数，不发送工作台或站点资料。")
        }
    }

    private func controls(_ snapshot: Snapshot) -> some View {
        Section {
            DatePicker("预报起点", selection: $start)
            LabeledContent("有效根数", value: "\(snapshot.items.count) 颗")
            if snapshot.rejected > 0 { Text("未识别或校验失败 \(snapshot.rejected) 项").foregroundStyle(DS.Palette.warning) }
            let available = filtered.filter { !$0.provisional && $0.eligible(start) }
            Button(search.isEmpty ? "选择全部已命名卫星（\(available.count)）" : "选择匹配的已命名卫星（\(available.count)）") {
                selected = Set(available.map(\.id))
            }.disabled(available.isEmpty)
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
                                    Text(item.display).font(.headline)
                                    Text("NORAD " + item.id + "  ·  " + item.epoch.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    if !item.eligible(start) { Text("超出历元范围").font(.caption).foregroundStyle(DS.Palette.warning) }
                                }
                                Spacer(minLength: 0)
                            }.frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
                        if online && !item.provisional {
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
        loading = true
        failed = nil
        defer { loading = false }
        data = await DutyJilinSource.shared.stored()
        do {
            let result = try await DutyJilinSource.shared.fetch()
            guard !Task.isCancelled else { return }
            data = result
            selected.formIntersection(result.items.map(\.id))
        } catch {
            if !Task.isCancelled { failed = (error as? DutySatelliteCatalog.Issue ?? .offline).localizedDescription }
        }
    }

    private func readFile(_ url: URL) async {
        defer { pending = nil }
        do {
            let bytes = try await Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw DutySatelliteCatalog.Issue.invalid
                }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                return try handle.read(upToCount: DutySatelliteCatalog.maximumBytes + 1) ?? Data()
            }.value
            await loadLocal(bytes)
        } catch { if !Task.isCancelled { failure = "请检查所选 TLE 文件是否可读。" } }
    }

    private func loadLocal(_ bytes: Data) async {
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try DutySatelliteCatalog.parse(bytes, publicOnly: false, received: Date())
            }.value
            guard !Task.isCancelled else { return }
            data = result
            selected = result.items.count == 1 ? [result.items[0].id] : []
            if let first = result.items.first, !first.eligible(start) { start = first.epoch }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func generate() async {
        defer { processing = false }
        let group = chosen, date = start
        let task = Task.detached(priority: .userInitiated) { try DutySatelliteCatalog.forecast(group, from: date) }
        do {
            let dataset = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            guard !Task.isCancelled else { return }
            apply(dataset, Dictionary(uniqueKeysWithValues: group.map { ($0.id, $0.epoch) }))
            dismiss()
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
