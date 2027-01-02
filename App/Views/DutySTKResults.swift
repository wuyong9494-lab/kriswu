import SwiftUI
import UIKit

@MainActor
enum DutyAuditArchive {
    typealias Log = DutySTKBatch.History
    static func file(_ store: AppStore) throws -> URL {
        guard let owner = DutyPlannerDrafts.scope(store), UIApplication.shared.isProtectedDataAvailable else {
            throw DutySTK.Issue("需在已解锁的设备上使用具备本机存储权限的值班账号。")
        }
        let fm = FileManager.default
        let root = try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        var folder = root.appendingPathComponent("DutyAuditSummaries",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var props = URLResourceValues()
        props.isExcludedFromBackup = true
        try folder.setResourceValues(props)
        return folder.appendingPathComponent(owner+".json")
    }
    static func read(_ store: AppStore) throws -> [Log] {
        let url = try file(store)
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        guard let n = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n <= 2*1024*1024 else {
            throw DutySTK.Issue("本机核对记录过大。")
        }
        return try JSONDecoder().decode([Log].self,from:Data(contentsOf:url))
    }
    static func add(_ report: DutySTKBatch.Output,store: AppStore) throws {
        let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "本机"
        let item = Log(report,version:version)
        var all = try read(store)
        guard !all.contains(where:{ $0.id == item.id }) else { return }
        all.insert(item,at:0)
        guard all.count <= 100 else { throw DutySTK.Issue("已保存 100 条记录，请先在历史中移除不需要的摘要。") }
        try write(all,store:store)
    }
    static func write(_ list: [Log],store: AppStore) throws {
        let bytes = try JSONEncoder().encode(list)
        guard bytes.count <= 2*1024*1024 else { throw DutySTK.Issue("摘要超过本机存储上限。") }
        try bytes.write(to:file(store),options:[.atomic,.completeFileProtection])
    }
}

struct DutyAuditArchiveView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var list = [DutySTKBatch.History]()
    @State private var removal: UUID?
    @State private var message: String?
    var catalogID: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let message { Text(message).foregroundStyle(DS.Palette.warning) }
                    if list.isEmpty && message == nil {
                        Label("暂无已保存的批次摘要",systemImage:"clock")
                    }
                    ForEach(list) { log in
                        DisclosureGroup {
                            Text("漏报 \(log.missing) · 多报 \(log.extra) · 未算 \(log.skipped)")
                            if let count = log.referenceCount, let matched = log.matched, count > 0 {
                                Text("已计算组 · 匹配 \(matched) / \(count) · 输入不同 \(log.inconsistent ?? 0) 组")
                            }
                            if (log.inconsistent ?? 0) > 0 {
                                Text("误差汇总已排除输入不同的组。").font(.footnote).foregroundStyle(.secondary)
                            }
                            ForEach(log.metrics.indices,id:\.self) { i in
                                let s = log.metrics[i]
                                let unit = DutySTK.Metric(rawValue:s.name)?.unit ?? ""
                                VStack(alignment:.leading,spacing:4) {
                                    Text("\(s.name) · \(s.failed)/\(s.count) 超差").font(.callout.bold())
                                    Text("RMS \(s.rms.formatted()) · 最大 \(s.peak.formatted()) \(unit)")
                                        .font(.footnote.monospacedDigit())
                                }
                            }
                            if catalogID == nil {
                                Button("删除此批次摘要",role:.destructive) { removal = log.id }
                            }
                        } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(log.created.formatted(date:.abbreviated,time:.standard)).font(.headline)
                                Text("构建 \(log.version) · \(log.passed)/\(log.total) 组在阈值内")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text(catalogID == nil ? "只保存版本、批次指标与已核对的目录编号。无原文件、站点或坐标。" :
                         "仅统计本星已计算的组。各批次使用的轨道、参考系与约束可能不同。")
                }
            }.appList().navigationTitle("对账历史").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("完成") { dismiss() } } }
            .onAppear { reload() }
            .alert("删除这条核对摘要？",isPresented:Binding(get:{removal != nil},set:{ if !$0 {removal = nil} })) {
                Button("取消",role:.cancel) {}
                Button("删除",role:.destructive) {
                    do {
                        let keep = try DutyAuditArchive.read(store).filter { $0.id != removal }
                        try DutyAuditArchive.write(keep,store:store)
                        reload()
                    } catch { message = error.localizedDescription }
                }
            }
        }.privacySensitive()
    }
    private func reload() {
        do {
            let all = try DutyAuditArchive.read(store)
            if let catalogID { list = all.compactMap { $0.forObject(catalogID) } } else { list = all }
            message = nil
        } catch { message = error.localizedDescription }
    }
}

struct DutySTKBatchResult: View {
    let output: DutySTKBatch.Output
    let scope: DutySTKBatch.Scope
    let minimum: Double
    private func context(_ row:DutySTKBatch.Entry) -> DutyAuditMapContext? {
        guard let track = scope.tracks.first(where:{ $0.name == row.name }) else { return nil }
        let site = (scope.imaging?.targets ?? scope.sites).first { $0.name == row.site }
        return .init(track:track,site:site,minimum:minimum,imaging:scope.imaging)
    }
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: DutySTKBatch.Entry?
    @State private var onlyIssues = false
    @State private var inputDifferences = false
    private func include(_ row:DutySTKBatch.Entry) -> Bool {
        if inputDifferences { return row.result?.differences.isEmpty == false }
        return !onlyIssues || row.result?.withinLimits != true
    }
    @State private var saved = false
    @State private var message: String?
    private var batchHeader: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("\(output.successes) / \(output.entries.count) 组在阈值内").font(.title2.bold())
            Text("核对 \(output.rows) 行 · 未算 \(output.skipped) 组").foregroundStyle(.secondary)
            if let rate = output.matchRate {
                Text("已计算组 · 匹配 " + String(output.matched) + " / " + String(output.referenceCount)
                     + String(format:" · %.2f%%",rate * 100))
                    .font(.subheadline.monospacedDigit())
            }
            Text("漏报 \(output.missing) · 多报 \(output.extra) · 输入不同 \(output.inconsistent) 组")
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            if let worst = output.worst, let value = worst.result?.summary.max(by:{
                $0.maximum/$0.metric.tolerance < $1.maximum/$1.metric.tolerance
            }) {
                Button { selected = worst } label: {
                    VStack(alignment:.leading,spacing:4) {
                        Text("最大相对阈值偏差 · \(worst.name)").font(.callout.bold())
                        Text(value.metric.rawValue+" · "+DutyOrbitExchange.n(value.maximum)+" "+value.metric.unit)
                        Text(DutySTK.stamp(value.worst)).font(.caption.monospacedDigit())
                    }
                }.buttonStyle(.borderless)
            }
        }.padding(.vertical,6)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    batchHeader
                    OrbitSave(title:"导出批次报告",name:"STK-Batch-UTC",formats:["xlsx","csv"]) { [output] ext in
                        if ext == "csv" { return DutyOrbitExchange.csv(DutySTKBatch.sheets(output,details:true)[2]) }
                        guard output.rows <= 12000 else { throw DutySTK.Issue("Excel 最多 12000 行，请改用 CSV 或缩小批次。") }
                        return WuMindXLSXExporter.makeWorkbook(sheets:DutySTKBatch.sheets(output,details:true))
                    }
                    if DutyPlannerDrafts.scope(store) != nil {
                        Button(saved ? "本机已保存摘要" : "保存本机摘要") {
                            do { try DutyAuditArchive.add(output,store:store); saved = true }
                            catch { message = error.localizedDescription }
                        }.disabled(saved)
                        if let message { Text(message).foregroundStyle(DS.Palette.warning) }
                    }
                } footer: { Text("Excel 包含条件和未计算的组。CSV 只导出已计算的明细行。摘要不含报告原文和点位。") }
                Section {
                    Toggle("只看需复核的组",isOn:$onlyIssues)
                    if output.inconsistent > 0 { Toggle("仅看输入条件不同的组",isOn:$inputDifferences) }
                    ForEach(output.entries.filter { include($0) }) { row in
                        Button { selected = row } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(row.name + (row.site.map { " · "+$0 } ?? "")).font(.headline)
                                Text(row.filename+" · "+row.title).font(.caption).foregroundStyle(.secondary)
                                Text(row.failure ?? row.status).font(.callout)
                                    .foregroundColor(row.result?.withinLimits == true ? Color.green : DS.Palette.warning)
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(row.result == nil)
                    }
                }
            }.appList().navigationTitle("批次结果").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(item:$selected) { row in
                if let result = row.result { DutyAuditSummary(result:result,epoch:row.epoch,mapContext:context(row)) }
            }
        }.privacySensitive()
    }
}

struct DutySTKTraceView: View {
    typealias Metric = DutySTK.Metric
    let result: DutySTK.Result
    let epoch: Date?
    let mapContext: DutyAuditMapContext?
    @State private var metric: Metric
    @State private var trace: DutySTK.Trace?
    @State private var selection: DutySTK.Trace.Point?
    @State private var count = 20
    init(result: DutySTK.Result,epoch: Date?,mapContext:DutyAuditMapContext? = nil) {
        self.result = result
        self.epoch = epoch
        self.mapContext = mapContext
        _metric = State(initialValue:result.summary.first?.metric ?? .position)
    }
    var body: some View {
        List {
            Section {
                Picker("指标",selection:$metric) {
                    ForEach(result.summary) { row in Text(row.metric.rawValue+" · "+row.metric.unit).tag(row.metric) }
                }
                if let trace, trace.metric == metric, let point = selection ?? trace.worst {
                    Text(String(format:"%+.6g",point.value) + " " + metric.unit).font(.title.bold().monospacedDigit())
                    Text(DutySTK.stamp(point.time)).font(.footnote.monospacedDigit())
                    chart(trace,point:point)
                    HStack {
                        Text("橙色超差 · 阈值 \(metric.tolerance.formatted()) \(metric.unit)").font(.footnote)
                        Spacer()
                        Button("最差时刻") { selection = nil }.buttonStyle(.borderless)
                    }
                    if let epoch { Text(String(format:"距历元 %+.3f 小时",point.time.timeIntervalSince(epoch)/3600)) }
                    let row = result.rows[point.id]
                    DutyAuditMapLink(context:mapContext,row:row,pairs:result.inputs)
                    if row.residuals[.x] != nil {
                        vector(row)
                    }
                } else { ProgressView() }
            } footer: { Text("横轴为 UTC 时间，中心线为零。拖动查看采样点。长序列保留各段极值，统计使用全部有效行。") }
            if let trace,trace.metric == metric {
                if !trace.hints.isEmpty {
                    Section("建议核查") {
                        ForEach(trace.hints,id:\.self) { Text($0).font(.callout) }
                    }
                }
                Section(trace.byOrbit ? "报告圈次" : (epoch == nil ? "距首行小时 · 报告未给圈次" : "距历元小时 · 报告未给圈次")) {
                    ForEach(trace.buckets.prefix(count)) { bucket in
                        VStack(alignment:.leading,spacing:4) {
                            LabeledContent(bucket.title,value:"\(bucket.failures)/\(bucket.count) 超差")
                            Text("RMS \(bucket.rms.formatted()) · 最大 \(bucket.peak.formatted()) \(metric.unit)")
                                .font(.footnote.monospacedDigit())
                            Text(DutySTK.stamp(bucket.at)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if count < trace.buckets.count { Button("显示更多") { count += 50 } }
                }
            }
        }.appList().navigationTitle("偏差分析").navigationBarTitleDisplayMode(.inline)
        .task(id:metric) {
            selection = nil; count = 20
            let analysis = await Task.detached(priority:.userInitiated) { [result,metric,epoch] in
                DutySTK.Trace(result:result,metric:metric,epoch:epoch)
            }.value
            if !Task.isCancelled { trace = analysis }
        }
    }
    @ViewBuilder private func vector(_ row: DutySTK.Difference) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text("地固误差向量 · m").font(.callout.bold())
            let maximum = max(1e-12,row.residuals[.position] ?? 0)
            ForEach([Metric.x,.y,.z]) { key in
                let value = row.residuals[key] ?? 0
                HStack {
                    Text(key.rawValue).font(.caption)
                    GeometryReader { geo in
                        let center = geo.size.width/2
                        let size = center*CGFloat(abs(value)/maximum)
                        Rectangle().fill(Color.accentColor).frame(width:size,height:6)
                            .offset(x:value < 0 ? center-size : center,y:4)
                        Rectangle().fill(.secondary).frame(width:1,height:14).offset(x:center)
                    }.frame(height:14)
                    Text(String(format:"%+.5g",value)).font(.caption.monospacedDigit())
                }
            }
        }
    }
    private func chart(_ trace: DutySTK.Trace,point: DutySTK.Trace.Point) -> some View {
        let tolerance = trace.metric.tolerance
        let limit = max(tolerance,abs(trace.worst?.value ?? 0))*1.15
        let minTime = trace.bounds?.lowerBound ?? point.time
        let duration = max(0.000001,(trace.bounds?.upperBound ?? point.time).timeIntervalSince(minTime))
        return GeometryReader { geo in
            Canvas { ctx,size in
                let mid = size.height/2, width = max(1,size.width-12)
                for level in [-tolerance,0,tolerance] {
                    let y = mid*(1-CGFloat(level/limit))
                    var line = Path()
                    line.move(to:.init(x:0,y:y)); line.addLine(to:.init(x:size.width,y:y))
                    ctx.stroke(line,with:.color(level == 0 ? .secondary : Color.orange.opacity(0.6)),lineWidth:1)
                }
                for sample in trace.samples {
                    let x = 6+width*CGFloat(sample.time.timeIntervalSince(minTime)/duration)
                    let y = mid*(1-CGFloat(sample.value/limit))
                    let r: CGFloat = sample.id == point.id ? 5 : 2
                    let color = abs(sample.value)>tolerance+1e-9 ? Color.orange : Color.accentColor
                    ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:2*r,height:2*r)),with:.color(color))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged { drag in
                let f = Double((drag.location.x-6)/max(1,geo.size.width-12))
                let t = minTime.addingTimeInterval(f*duration)
                selection = trace.samples.min { abs($0.time.timeIntervalSince(t)) < abs($1.time.timeIntervalSince(t)) }
            })
        }.frame(height:155)
    }
}
