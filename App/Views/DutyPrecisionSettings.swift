import SwiftUI
import UniformTypeIdentifiers

/// Keep file access and parsing outside the main actor. Security-scoped access
/// ends before the validated in-memory data is attached to a new forecast.
private enum DutyPrecisionFile {
    static func read(_ url: URL, limit: Int) throws -> Data {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw DutyGlobeCSV.Problem("请选择本机可读取的文件。")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let bytes = try input.read(upToCount: limit + 1) ?? Data()
        try Task.checkCancellation()
        return bytes
    }
}

@MainActor
private struct DutyPrecisionImport<Value: Sendable, Details: View>: View {
    let title: String
    let limit: Int
    let parse: @Sendable (Data) throws -> Value
    @Binding var value: Value?
    var downloadEOP = false
    @ViewBuilder var details: () -> Details

    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    private enum Request: Equatable, Sendable {
        case file(URL)
        case official
    }
    @State private var selected: Request?
    @State private var confirm = false
    @ObservedObject private var account = AppAccountManager.shared
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        issue = nil
                        choosing = true
                    } label: {
                        if selected != nil { ProgressView(selected == .official ? "获取并校验中" : "校验中") }
                        else { Label(value == nil ? "选择文件" : "更换文件", systemImage: "doc.badge.plus") }
                    }
                    .disabled(selected != nil)
                    if downloadEOP && !account.isExternalRestricted && !AppStore.isDemo {
                        Button { confirm = true } label: {
                            Label("从 IERS 更新本次数据", systemImage: "arrow.down.circle")
                        }
                        .accessibilityIdentifier("duty.precision.downloadEOP")
                        .disabled(selected != nil)
                    }
                    if let issue { Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(DS.Palette.danger) }
                    if value != nil {
                        Button("移除本次设置", role: .destructive) { value = nil; dismiss() }
                            .disabled(selected != nil)
                    }
                } footer: {
                    Text("文件仅在本机使用。设置只影响此后重新导入或推演的轨道。")
                }
                details()
            }
            .appList()
            .confirmationDialog("访问 IERS 官方数据中心",isPresented:$confirm,titleVisibility:.visible) {
                Button("下载 finals2000A.all") {
                    guard !account.isExternalRestricted && !AppStore.isDemo else { return }
                    issue = nil
                    selected = .official
                }
                Button("取消",role:.cancel) {}
            } message: {
                Text("仅从 datacenter.iers.org 下载公开表，约 4 MB。不会发送卫星、位置或账号数据。校验通过后替换本次使用的表。")
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) {
                switch $0 {
                case .success(let url): selected = .file(url)
                case .failure: issue = "文件读取失败，请确认已下载到本机。"
                }
            }
            .task(id: selected) {
                guard let request = selected else { return }
                defer { selected = nil }
                let read = parse, maximum = limit
                let worker = Task.detached(priority: .userInitiated) {
                    switch request {
                    case .file(let url): return try read(DutyPrecisionFile.read(url, limit: maximum))
                    case .official: return try await read(DutyDynamicsEOP.download())
                    }
                }
                do {
                    let source = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                        onCancel: { worker.cancel() })
                    guard !Task.isCancelled, !account.isExternalRestricted else { return }
                    if request == .official && AppStore.isDemo { return }
                    value = source
                } catch is CancellationError {
                    return
                } catch let problem as DutyGlobeCSV.Problem {
                    issue = problem.localizedDescription
                } catch {
                    issue = request == .official ? "公开表下载失败，请检查网络或导入本地文件。原表已保留。" : "请检查文件是否已下载，或重新选择文件。"
                }
            }
        }
        .privacySensitive()
    }
}

@MainActor
struct DutyPrecisionButton: View {
    @Binding var table: DutyPrecision.Table?
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            LabeledContent {
                Text(table == nil ? "未设置" : "已载入").font(.subheadline)
            } label: {
                Label("地球定向 EOP", systemImage: "globe.asia.australia")
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("duty.precision.eop")
        .sheet(isPresented: $showing) {
            DutyPrecisionImport(title: "地球定向", limit: DutyPrecision.Table.byteLimit,
                                parse: { try DutyPrecision.Table.parse($0) }, value: $table,downloadEOP: true) {
                if let table {
                    Section("当前表") {
                        Label(table.source, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(table.label).font(.callout.monospacedDigit())
                        LabeledContent("当前时刻",value:table.status(at:Date()))
                        if table.includesPrediction { Text("内含 IERS 预报段，请核对使用时段。") }
                        if table.missingLOD { Text("缺少日长的时段按标称自转速度计算。") }
                        if table.missingPole { Text("缺少 dX、dY 的时段不校正天极偏移。") }
                        if table.inferredLeap { Text("闰秒表更新至 2017 年。如有新增，请用含 TAI−UTC 的完整 CSV。") }
                    }
                }
                Section("使用范围") {
                    Text("提供 UT1、极移和日长修正。无表时，TEME 按 UTC 近似 UT1，忽略极移。GCRF 和 EME2000 必须提供同一时段的数据。")
                    Text("从 IERS 下载 finals2000A.all，或导入连续日期的 CSV。每日一行，时间为 UTC 零时。文件上限 6 MB，不能跨闰秒推演。")
                }
                Section("CSV 表头 · 二选一") {
                    Text(DutyPrecision.Table.header).textSelection(.enabled).font(.footnote.monospaced())
                    Text(DutyPrecision.Table.longHeader).textSelection(.enabled).font(.footnote.monospaced())
                    Text("MJD 为整数简化儒略日，UT1−UTC 和 TAI−UTC 用秒，极移用角秒，日长用毫秒，dX、dY 用毫角秒。")
                }
            }
        }
    }
}

@MainActor
struct DutyPrecisionGravityButton: View {
    @Binding var field: DutyPrecision.Gravity?
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label(field?.summary ?? "导入静态重力场", systemImage: "square.stack.3d.up")
        }
        .accessibilityIdentifier("duty.precision.gravity")
        .sheet(isPresented: $showing) {
            DutyPrecisionImport(title: "静态重力场", limit: DutyPrecision.Gravity.byteLimit,
                                parse: { try DutyPrecision.Gravity.parse($0) }, value: $field) {
                if let field {
                    let presets = Set([2,4,12,24,36,50,70,field.degree,field.available]).filter { $0 <= field.available }.sorted()
                    Section("计算参数") {
                        LabeledContent("模型", value: field.name)
                        LabeledContent("原始阶数", value: String(field.originalDegree))
                        Stepper("计算阶数 \(field.degree)", value:Binding(get:{ field.degree }, set:{ degree in
                            let order = field.order == field.degree ? degree : min(field.order,degree)
                            if let value = try? field.selecting(degree:degree,order:order) { self.field = value }
                        }),in:2...field.available).accessibilityIdentifier("duty.gravity.degree")
                        Stepper("最大次数 \(field.order)", value:Binding(get:{ field.order }, set:{ order in
                            if let value = try? field.selecting(degree:field.degree,order:order) { self.field = value }
                        }),in:0...field.degree).accessibilityIdentifier("duty.gravity.order")
                        Picker("常用截断", selection:Binding(get:{ field.degree == field.order ? field.degree : 0 },set:{ n in
                            if let value = try? field.selecting(degree:n, order:n) { self.field = value }
                        })) {
                            if field.degree != field.order { Text("自定义").tag(0) }
                            ForEach(presets, id:\.self) { n in
                                Text("\(n) × \(n)").tag(n)
                            }
                        }
                        LabeledContent("GM", value: "\(field.mu) km³/s²")
                        LabeledContent("参考半径", value: "\(field.radius) km")
                        LabeledContent("潮汐系统", value: field.tide)
                    }
                }
                Section("文件要求") {
                    Text("使用 ICGEM 的 fully_normalized 静态 .gfc 文件，最大 16 MB，最高 70 阶 70 次。保留文件中的地球引力常数、参考半径和潮汐系统。")
                    Text("阶次越高，计算和耗电量越大。与 STK 核对时应选择相同的阶次和潮汐系统。")
                    Text("选择 GCRF 或 EME2000 并载入地球定向表。时变系数需预先在授权工具中处理。")
                }
            }
        }
    }
}

struct DutyPrecisionDetails: View {
    let track: DutyGlobe.Track
    let date: Date

    var body: some View {
        if let info = track.precision {
            Section {
                DisclosureGroup {
                    LabeledContent("原坐标系", value: info.frame)
                    if let epoch = info.epoch { LabeledContent("历元", value: epoch.ISO8601Format()) }
                    Text(info.method)
                    Text(info.earthOrientation)
                    ForEach(info.notes, id: \.self) { Text($0).foregroundStyle(.secondary) }
                } label: {
                    Label(track.precisionLabel, systemImage: "slider.horizontal.3")
                }
                if let state = track.state(at: date) {
                    DisclosureGroup {
                        Text(date.ISO8601Format())
                        vector(state.position, unit: "km")
                        vector(state.velocity, unit: "km/s")
                    } label: {
                        Label("当前地固系状态", systemImage: "scope")
                    }
                }
            }
            .font(.callout)
            .textSelection(.enabled)
        }
    }

    private func vector(_ values: SIMD3<Double>, unit: String) -> some View {
        VStack(alignment: .leading) {
            Text(unit).foregroundStyle(.secondary)
            Text(String(format: "X %+.8f\nY %+.8f\nZ %+.8f", values.x, values.y, values.z))
                .font(.footnote.monospaced())
        }
    }
}

private final class DutyDynamicsEOP: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func download() async throws -> Data {
        let endpoint = URL(string:"https://datacenter.iers.org/data/9/finals2000A.all")!
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration:config,delegate:DutyDynamicsEOP(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(from:endpoint)
        let cap = DutyPrecision.Table.byteLimit
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == endpoint, http.expectedContentLength <= cap else { throw URLError(.badServerResponse) }
        var data = Data()
        data.reserveCapacity(4_000_000)
        for try await byte in bytes {
            if data.count.isMultiple(of:65_536) { try Task.checkCancellation() }
            guard data.count < cap else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}

@MainActor
struct DutyDynamicsButton: View {
    @Binding var input: DutyDynamicsInput?
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            LabeledContent {
                Text(input?.title ?? "未设置").font(.subheadline)
            } label: {
                Label("外力数据",systemImage:"sun.max")
            }
        }
        .accessibilityIdentifier("duty.precision.forcing")
        .sheet(isPresented:$open) {
            DutyPrecisionImport(title:"外力数据",limit:DutyDynamicsInput.limit,
                                parse:{ try DutyDynamicsInput.parse($0) }, value:$input) {
                if let input {
                    Section("本次推演") {
                        LabeledContent("卫星",value:input.object)
                        LabeledContent("惯性系",value:input.frame.rawValue)
                        LabeledContent("样本",value:String(input.count))
                        Text(input.first.ISO8601Format() + "\n" + input.last.ISO8601Format())
                            .font(.footnote.monospacedDigit())
                        ForEach(input.notes,id:\.self) { line in Text(line).font(.footnote) }
                    }
                }
                DutyDynamicsFormat()
            }
        }
    }
}

private struct DutyDynamicsFormat: View {
    var body: some View {
        Section("本地 JSON · 字段说明") {
            Text("顶层必须含来源 source、卫星名 object、惯性系 frame、日月引力开关 third_body 和逐时刻数组 rows。仅用已获准数据。")
            Text("支持 GCRF 或 EME2000。每行 utc 为带 Z 的 UTC 时间，所有时刻严格递增并覆盖推演时段。最大 8 MB。")
            DisclosureGroup("日月引力") {
                Text("third_body 为 true 时，逐行填写地心几何状态。位置单位 km，速度 km/s，每项为三个分量的数组，最大间隔 3600 秒。")
                Text("sun_km, sun_km_s, moon_km, moon_km_s").font(.footnote.monospaced()).textSelection(.enabled)
            }
            DisclosureGroup("太阳光压") {
                Text("顶层提供 mass_kg、srp_area_m2 和 cr。每行含 sun_km、sun_km_s。采用 1 AU 处 4.56 μPa、平方反比球形模型及半影修正。")
            }
            DisclosureGroup("大气阻力") {
                Text("顶层提供 mass_kg、drag_area_m2、cd 和密度来源 density_source。请由已考虑空间天气的授权大气模型提供沿轨密度剖面，间隔最多 300 秒。")
                Text("每行含 density_kg_m3、参考椭球高 height_km、密度标高 scale_height_km。按对数密度插值，超出一个标高时停止。")
            }
        }
    }
}
