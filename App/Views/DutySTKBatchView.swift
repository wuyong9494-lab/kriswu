import SwiftUI
import UniformTypeIdentifiers

/// Batches are intentionally volatile. Only a user-requested, de-identified
/// summary may outlive the sheet. Never store security-scoped URLs.
@MainActor
struct DutySTKBatchView: View {
    typealias Batch = DutySTKBatch
    let scope: Batch.Scope
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @State private var inputs = [Batch.Input]()
    @State private var added = [DutyGlobe.Station]()
    @State private var start = ""
    @State private var end = ""
    @State private var minimum = "0"
    @State private var picking = false
    @State private var approved = false
    @State private var busy = false
    @State private var error: String?
    @State private var output: Batch.Output?
    @State private var task: Task<Void,Never>?
    @State private var token = UUID()
    @State private var newPoint = false
    @State private var unresolvedOnly = false
    @State private var openHistory = false
    @FocusState private var typing: Bool

    private var current: Batch.Scope {
        .init(tracks:scope.tracks,sites:scope.sites+added,imaging:scope.imaging)
    }
    private var windows: Bool { scope.imaging == nil && inputs.contains { $0.report.windows } }
    private var openCount: Int { inputs.filter { !$0.resolved }.count }
    private var resolved: Int { inputs.count-openCount }
    private var permitted: Bool {
        !AppStore.isDemo && !account.isExternalRestricted && !scope.tracks.contains { $0.simulation != nil }
    }
    var body: some View {
        NavigationStack {
            Group {
                if !permitted { Label("此模式不可核对业务文件",systemImage:"lock") }
                else { content }
            }
            .navigationTitle(scope.imaging == nil ? "批量对账" : "批量成像对账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("关闭") { cancel(); dismiss() } }
                ToolbarItem(placement:.primaryAction) {
                    if permitted { Button("历史") { openHistory = true }.disabled(busy).accessibilityIdentifier("duty.batch.history") }
                }
                ToolbarItemGroup(placement:.keyboard) { Spacer(); Button("收起") { typing = false } }
            }
            .fileImporter(isPresented:$picking,allowedContentTypes:[.data],allowsMultipleSelection:true) { picked in
                switch picked {
                case let .success(urls): if !urls.isEmpty { load(urls) }
                case let .failure(e): error = e.localizedDescription
                }
            }
            .sheet(isPresented:$newPoint) {
                BatchSiteEditor(names:current.locations) { site in
                    added.append(site)
                    for i in inputs.indices where inputs[i].site == nil && inputs[i].report.site == site.name {
                        inputs[i].site = site.name
                    }
                    approved = false
                }
            }
            .sheet(isPresented:$openHistory) { DutyAuditArchiveView() }
            .sheet(item:$output) { DutySTKBatchResult(output:$0,scope:current,minimum:windows ? Double(minimum) ?? 0 : 0) }
            .alert("批量核对",isPresented:Binding(get:{error != nil},set:{ if !$0 {error = nil} })) {
                Button("知道了") { }
            } message: { Text(error ?? "") }
        }
        .onDisappear { cancel() }
        .privacySensitive()
    }
    private var content: some View {
        List {
            Section {
                VStack(alignment:.leading,spacing:8) {
                    Label("STK   /   UTC",systemImage:"square.stack.3d.up").font(.caption.bold()).foregroundStyle(.cyan)
                    Text(inputs.isEmpty ? "一次核对多颗卫星" : "\(resolved) / \(inputs.count) 组已配对")
                        .font(.title2.bold().monospacedDigit())
                    if inputs.isEmpty {
                        Text("可多选文件，或在一张表中用 Satellite、Target 列区分对象。可选 Revolution 列统计圈次。")
                    } else {
                        ProgressView(value:Double(resolved),total:Double(inputs.count)).tint(.mint)
                        Text("\(inputs.reduce(0){ $0+$1.report.rows.count }) 行参考数据 · \(openCount) 组待指定")
                    }
                }.font(.footnote).foregroundStyle(.white).padding(18)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .background(LinearGradient(colors:[Color(red:0.04,green:0.10,blue:0.22),Color(red:0.05,green:0.30,blue:0.41)],
                                               startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:19))
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                Button { picking = true } label: {
                    Label(inputs.isEmpty ? "选择 STK 报告" : "更换整批报告",systemImage:"doc.on.doc")
                        .frame(minHeight:44)
                }.accessibilityIdentifier("duty.batch.import")
            } footer: { Text("仅本机读取。最多 64 个 UTF-8 文件，合计 16 MB、4 万行。") }
            if !inputs.isEmpty {
                settings
                Section { DutyInputGuide() }
                if let imaging = scope.imaging {
                    Section("成像分析时段") {
                        Text(DutySTK.stamp(imaging.interval.lowerBound))
                        Text(DutySTK.stamp(imaging.interval.upperBound))
                    }.font(.footnote.monospacedDigit())
                }
                if scope.imaging == nil && inputs.contains(where:{ $0.report.needsSite }) {
                    Button { newPoint = true } label: { Label("手动添加本次站点",systemImage:"mappin.and.ellipse") }
                }
                Section {
                    if openCount > 0 || unresolvedOnly {
                        Toggle("只看未匹配",isOn:$unresolvedOnly)
                    }
                    let stars = current.names, sites = current.locations
                    ForEach($inputs) { $input in
                        if !unresolvedOnly || !input.resolved {
                            DutyAuditPair(input:$input,stars:stars,sites:sites) { approved = false }
                        }
                    }
                } header: { Text("逐组检查 · 点按调整") } footer: {
                    Text("未配对的组会在结果中单列。重名或来源不明确时，请先核实对象。")
                }
                Section {
                    Toggle("已核对对象、参考系、时段及约束",isOn:$approved)
                        .accessibilityIdentifier("duty.batch.consent")
                }
            }
        }.appList().disabled(busy).scrollDismissesKeyboard(.interactively)
        .onChange(of:[start,end,minimum]) { _ in approved = false }
        .safeAreaInset(edge:.bottom) {
            if busy || !inputs.isEmpty {
                Button { if busy { cancel() } else { execute() } } label: {
                    HStack {
                        if busy { ProgressView() }
                        Text(busy ? "处理中 · 点此取消" : "核对 \(resolved) 组")
                    }.frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(.borderedProminent).disabled(!busy && (!approved || resolved == 0))
                    .accessibilityIdentifier("duty.batch.run").padding(.horizontal).padding(.vertical,8).background(.regularMaterial)
            }
        }
    }
    @ViewBuilder private var settings: some View {
        if windows {
            Section {
                input("开始 UTC",$start)
                input("结束 UTC",$end)
                input("最低仰角 °",$minimum)
            } header: { Text("统一 Access 场景") }
            footer: { Text("请填写完整场景时间。约束不同的报告需分批处理。") }
        }
    }
    private func input(_ label: String,_ value: Binding<String>) -> some View {
        VStack(alignment:.leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label,text:value).focused($typing).textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(.callout.monospacedDigit())
        }
    }
    private func cancel() { token = UUID(); task?.cancel(); task = nil; busy = false }
    private func load(_ urls: [URL]) {
        guard permitted, !busy else { return }
        let active = current
        run {
            guard urls.count <= Batch.fileCount else { throw DutySTK.Issue("最多选择 64 个文件。") }
            var files = [(String,Data)](), remaining = Batch.bytesLimit
            for url in urls {
                try Task.checkCancellation()
                let bytes = try Self.bytes(url,limit:min(DutySTK.maxBytes,remaining))
                files.append((url.lastPathComponent,bytes))
                remaining -= bytes.count
            }
            return try Batch.read(files,scope:active)
        } done: { values in
            inputs = values; approved = false; unresolvedOnly = false
            let dataset = DutyGlobe.Dataset(tracks:scope.tracks,stations:scope.sites)
            if let range = dataset.interval {
                start = DutySTK.stamp(range.lowerBound)
                end = DutySTK.stamp(range.upperBound)
            }
        }
    }
    nonisolated private static func bytes(_ url: URL,limit: Int) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {
            throw DutySTK.Issue("仅支持本地普通文件。")
        }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount:limit+1) ?? Data()
        guard bytes.count <= limit else { throw DutySTK.Issue("单个文件上限 8 MB，整批上限 16 MB。") }
        return bytes
    }
    private func execute() {
        guard !busy, approved, permitted else { return }
        var context = Batch.Context()
        if windows {
            var time = DutySTK.Time()
            guard let a = time.parse(start),let b = time.parse(end),a < b,b.timeIntervalSince(a) <= 7*86400,
                  let el = Double(minimum),(0...90).contains(el) else {
                error = "请使用 UTC，场景区间最多 7 天，最低仰角在 0 至 90 度之间。"; return
            }
            context = .init(interval:a...b,elevation:el)
        }
        let resolved = current, all = inputs, conditions = context
        run { try Batch.execute(all,scope:resolved,context:conditions,fingerprint:DutyStudyLibrary.fingerprint) } done: { output = $0 }
    }
    private func run<T:Sendable>(_ build:@escaping @Sendable () throws -> T,done:@escaping (T)->Void) {
        busy = true; typing = false; error = nil
        let id = UUID(); token = id
        task = Task {
            let job = Task.detached(priority:.userInitiated,operation:build)
            let outcome = await withTaskCancellationHandler(operation:{ await job.result },onCancel:{job.cancel()})
            guard !Task.isCancelled, token == id else { return }
            busy = false
            guard permitted else { return }
            switch outcome {
            case .success(let value): done(value)
            case .failure(let e): error = e.localizedDescription
            }
        }
    }
}

private struct DutyAuditPair: View {
    @Binding var input: DutySTKBatch.Input
    let stars: [String]
    let sites: [String]
    let changed: () -> Void
    var body: some View {
        DisclosureGroup {
            picker("卫星",$input.track,stars)
            if input.report.needsSite { picker("目标",$input.site,sites) }
            if input.report.hasRoll { Toggle("参照左摆为正",isOn:$input.leftPositive) }
            if !input.report.ignored.isEmpty {
                Text("未参与的列 " + input.report.ignored.joined(separator:"、")).foregroundStyle(DS.Palette.warning)
            }
        } label: {
            VStack(alignment:.leading,spacing:5) {
                Text(input.filename).lineLimit(2).font(.footnote).foregroundStyle(.secondary)
                if !input.identifier.isEmpty { Text(input.identifier).font(.headline) }
                Label([input.track ?? "指定卫星",input.report.needsSite ? (input.site ?? "指定目标") : nil].compactMap{$0}.joined(separator:" · "),
                      systemImage:input.resolved ? "link" : "questionmark.circle").foregroundColor(input.resolved ? .primary : DS.Palette.warning)
                Text("\(input.report.title) · \(input.report.rows.count) 行").font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical,4)
        }
        .onChange(of:input.track) { _ in changed() }
        .onChange(of:input.site) { _ in changed() }
        .onChange(of:input.leftPositive) { _ in changed() }
    }
    private func picker(_ name: String, _ binding: Binding<String?>, _ options: [String]) -> some View {
        Picker(name,selection:binding) {
            Text("未指定").tag(nil as String?)
            ForEach(options,id:\.self) { Text($0).tag(Optional($0)) }
        }
    }
}

private struct BatchSiteEditor: View {
    let names: [String]
    let save: (DutyGlobe.Station) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var h = ""
    private var point: DutyGlobe.Station? {
        let key = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...64).contains(key.count),!names.contains(where:{ $0.caseInsensitiveCompare(key) == .orderedSame }),
              let a = Double(lat),let b = Double(lon),let c = Double(h),(-90...90).contains(a),
              (-180...180).contains(b),(-500...10000).contains(c) else { return nil }
        return .init(name:key,point:.init(latitude:a,longitude:b,altitude:c/1000))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("WGS84") {
                    TextField("与报告一致的站名",text:$name)
                    TextField("纬度 °",text:$lat)
                    TextField("经度 °",text:$lon)
                    TextField("椭球高 m",text:$h)
                }.textInputAutocapitalization(.never).autocorrectionDisabled()
            }.navigationTitle("本次站点").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("添加") { if let point { save(point); dismiss() } }.disabled(point == nil)
                }
            }
        }
    }
}
