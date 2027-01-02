import SwiftUI
import UniformTypeIdentifiers
import UIKit

private struct OrbitDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
}

struct OrbitSave: View {
    let title: String
    let name: String
    let formats: [String]
    let build: @Sendable (String) throws -> Data
    @ObservedObject private var account = AppAccountManager.shared
    @State private var file: OrbitDocument?
    @State private var writing = false
    @State private var ext = "csv"
    @State private var busy = false
    @State private var message: String?
    @State private var worker: Task<Void,Never>?
    var body: some View {
        Group {
            if account.isExternalRestricted || AppStore.isDemo {
                Label("当前模式不可导出",systemImage:"lock").foregroundStyle(.secondary)
            } else if busy {
                ProgressView("生成中")
            } else {
                Menu {
                    ForEach(formats,id:\.self) { fmt in
                        Button(caption(fmt)) { save(fmt) }
                    }
                } label: {
                    Label(title,systemImage:"square.and.arrow.up").frame(minHeight:44)
                }
            }
        }
        .fileExporter(isPresented:$writing,document:file,
                      contentType:UTType(filenameExtension:ext) ?? .data,defaultFilename:name+"."+ext) { result in
            defer { file = nil }
            if case let .failure(error) = result { message = error.localizedDescription }
        }
        .alert("导出文件",isPresented:Binding(get:{ message != nil },set:{ if !$0 { message = nil } })) {
            Button("知道了",role:.cancel) { }
        } message: { Text(message ?? "") }
        .onDisappear { worker?.cancel(); busy = false }
    }
    private func caption(_ ext: String) -> String {
        switch ext {
        case "xlsx": return "Excel · 全部明细与条件"
        case "csv": return "CSV · 明细"
        case "pdf": return "PDF · 分析报告"
        case "oem": return "OEM · 地固系状态"
        default: return ext.uppercased() + " · 地图图层"
        }
    }
    private func save(_ format: String) {
        guard !busy, !account.isExternalRestricted, !AppStore.isDemo else { return }
        let generate = build
        ext = format
        busy = true
        worker = Task { @MainActor in
            let job = Task.detached(priority:.userInitiated) { try generate(format) }
            let result = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            busy = false
            guard !account.isExternalRestricted else { return }
            switch result {
            case let .success(bytes): file = OrbitDocument(bytes); writing = true
            case let .failure(error): message = error.localizedDescription
            }
        }
    }
}

struct DutyOrbitExport: View {
    let track: DutyGlobe.Track
    let source: String
    @State private var object = ""
    @State private var oemName = ""
    var body: some View {
        DisclosureGroup("导出星历") {
            if !track.isOEM {
                Text("当前轨道只有位置。导出地固状态需载入带速度的星历或根数。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(alignment:.leading,spacing:8) {
                Text("按当前采样时刻导出 ITRF 近似地固位置与速度。OEM 分段采用三次 Hermite 插值，重读结果可与原模型不同。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("国际标识（导出 OEM 时填写）",text:$object)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                let id = object.trimmingCharacters(in:.whitespacesAndNewlines)
                let alias = oemName.trimmingCharacters(in:.whitespacesAndNewlines)
                if !id.isEmpty {
                    TextField("OEM 英文名，留空沿用原名",text:$oemName)
                        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    Text("原名含中文或特殊字符时，请填写英文名。只用于本次文件。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                OrbitSave(title:"保存地固状态",name:"Orbit-UTC",formats:id.isEmpty ? ["csv"] : ["csv","oem"]) { [track] format in
                    try DutyOrbitExchange.states(track,objectID:format == "oem" ? id : nil,objectName:alias.isEmpty ? nil : alias)
                }
                }.padding(.top,12)
            }
        }.card()
    }
}

struct DutyReportExport: View {
    let report: DutyImaging.Report
    let source: String
    var body: some View {
        if source.contains("演示") || source.contains("模拟") || source.contains("示例") {
            Label("演示不可导出",systemImage:"lock").foregroundStyle(.secondary)
        } else {
            OrbitSave(title:"导出全部",name:"Imaging-UTC",formats:report.candidates.isEmpty ?
                      ["xlsx","pdf"] : ["xlsx","csv","pdf","geojson","kml","kmz"]) { [report,source] format in
                switch format {
                case "csv": return DutyOrbitExchange.csv(DutyOrbitExchange.imaging(report,source:source)[0])
                case "xlsx": return WuMindXLSXExporter.makeWorkbook(sheets:DutyOrbitExchange.imaging(report,source:source))
                case "pdf": return try OrbitPDF.render(DutyOrbitExchange.imaging(report,source:source),title:"成像分析")
                default: return try DutyOrbitExchange.map(report,source:source,format:format)
                }
            }
        }
    }
}

enum OrbitPDF {
    static func render(_ sheets: [DutyOrbitExchange.Sheet], title: String) throws -> Data {
        guard sheets.reduce(0,{ $0+$1.rows.count }) <= 1200 else {
            throw DutySTK.Issue("PDF 明细超出 1200 行，请缩短时段或导出 Excel。")
        }
        let renderer = UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:595,height:842))
        return renderer.pdfData { context in
            let dark = UIColor(red:0.04,green:0.12,blue:0.24,alpha:1)
            let ink = UIColor(red:0.03,green:0.34,blue:0.42,alpha:1)
            var y: CGFloat = 0, page = 0
            func begin(_ subtitle: String) {
                context.beginPage()
                page += 1
                dark.setFill()
                UIRectFill(CGRect(x:0,y:0,width:595,height:71))
                (title + "    /    " + subtitle).draw(at:CGPoint(x:32,y:24),withAttributes:[
                    .font:UIFont.boldSystemFont(ofSize:19),.foregroundColor:UIColor.white])
                ("UTC     ·     " + DutySTK.stamp(Date()) + "                                      " + String(page))
                    .draw(at:CGPoint(x:32,y:803),withAttributes:[.font:UIFont.monospacedDigitSystemFont(ofSize:10,weight:.regular),.foregroundColor:ink])
                y = 90
            }
            for sheet in sheets.reversed() {
                begin(sheet.name)
                for (index,row) in sheet.rows.enumerated() {
                    if Task.isCancelled { return }
                    let pairs = zip(sheet.headers,row).filter { !$1.isEmpty }.map { $0 + "  " + $1 }
                    let text = "\(index+1)    " + pairs.joined(separator:"     /     ")
                    let attr: [NSAttributedString.Key:Any] = [
                        .font:UIFont.systemFont(ofSize:11),.foregroundColor:index.isMultiple(of:2) ? dark : ink]
                    let lines = NSAttributedString(string:text,attributes:attr)
                    let options: NSStringDrawingOptions = [.usesLineFragmentOrigin,.usesFontLeading]
                    let height = ceil(lines.boundingRect(with:CGSize(width:528,height:10000),options:options,context:nil).height)
                    if y+height > 784 { begin(sheet.name) }
                    var offset: CGFloat = 0
                    repeat {
                        let h = min(680,height-offset)
                        context.cgContext.saveGState()
                        context.cgContext.clip(to:CGRect(x:32,y:y,width:531,height:h))
                        lines.draw(with:CGRect(x:32,y:y-offset,width:528,height:height+1),options:options,context:nil)
                        context.cgContext.restoreGState()
                        offset += h
                        y += h+16
                        if offset < height { begin(sheet.name) }
                    } while offset < height
                }
            }
        }
    }
}

struct DutyAuditSummary: View {
    let result: DutySTK.Result
    var epoch: Date?
    var mapContext: DutyAuditMapContext?
    @Environment(\.dismiss) private var dismiss
    @State private var issuesOnly = true
    @State private var shown = 40
    private var issues: [DutySTK.Difference] { result.rows.filter { !$0.issues.isEmpty || !$0.outliers.isEmpty } }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    summaryHeader
                    if !result.summary.isEmpty {
                        NavigationLink {
                            DutySTKTraceView(result:result,epoch:epoch,mapContext:mapContext)
                        } label: { Label("误差向量、时间趋势与圈次",systemImage:"chart.xyaxis.line") }
                    }
                    if result.extra+result.missing > 0 { Text("漏报 \(result.missing) · 多报 \(result.extra)") }
                    ForEach(result.warnings.indices,id:\.self) { i in
                        Text(result.warnings[i]).font(.callout).foregroundStyle(DS.Palette.warning)
                    }
                    DisclosureGroup("对账条件") {
                        let count = result.conditions.count - result.inputs.count
                        ForEach(0..<count,id:\.self) { i in Text(result.conditions[i]).font(.footnote) }
                    }
                    OrbitSave(title:"保存对账报告",name:"Comparison-UTC",formats:["xlsx","csv","pdf"]) { [result] format in
                        let sheets = DutyOrbitExchange.audit(result)
                        if format == "csv" { return DutyOrbitExchange.csv(sheets[0]) }
                        if format == "pdf" { return try OrbitPDF.render(sheets,title:"精度核对") }
                        return WuMindXLSXExporter.makeWorkbook(sheets:sheets)
                    }
                }
                worstSection
                Section("绝对偏差 · 展开查看统计") {
                    ForEach(result.summary) { s in metric(s) }
                }
                Section {
                    Toggle("仅看需核对的行",isOn:$issuesOnly)
                    let rows = issuesOnly ? issues : result.rows
                    if rows.isEmpty { Text("没有待核对的行").foregroundStyle(.secondary) }
                    ForEach(rows.prefix(shown)) { row in detail(row) }
                    if shown < rows.count { Button("继续查看") { shown += 80 } }
                } header: { Text("逐行核对 · 本地减参考") }
            }
            .navigationTitle("对账结果").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
        }.privacySensitive()
    }
    @ViewBuilder private var summaryHeader: some View {
        Label(result.verdict,systemImage:result.withinLimits ? "checkmark.seal" : "exclamationmark.circle")
            .font(.title3.bold()).foregroundColor(result.withinLimits ? Color.green : DS.Palette.warning)
        Text(result.title).font(.headline)
        if let rate = result.matchRate {
            Text("参考 \(result.referenceCount) 行 · 匹配 \(result.matched) 行 · " + String(format:"%.2f%%",rate*100))
                .font(.headline.monospacedDigit())
        }
        Text("共 \(result.rows.count) 行 · 超差 \(result.failed) · 待核 \(result.flagged)")
        if !result.inputs.isEmpty { DutyAuditInputs(pairs:result.inputs) }
    }

    @ViewBuilder private var worstSection: some View {
        if let worst = result.summary.max(by:{ $0.maximum/$0.metric.tolerance < $1.maximum/$1.metric.tolerance }),
           worst.failures > 0, let row = result.rows.first(where:{ $0.time == worst.worst && abs($0.residuals[worst.metric] ?? 0) == worst.maximum }) {
            Section("最大相对阈值偏差") {
                Text(worst.metric.rawValue + " · " + DutyOrbitExchange.n(worst.maximum) + " " + worst.metric.unit)
                    .font(.title3.weight(.medium).monospacedDigit())
                Text(DutySTK.stamp(row.time)).font(.footnote.monospacedDigit())
                DutyAuditMapLink(context:mapContext,row:row,pairs:result.inputs)
            }
        }
    }

    private func metric(_ s: DutySTK.Summary) -> some View {
        DisclosureGroup {
            LabeledContent("有效 / 超差",value:"\(s.count) / \(s.failures)")
            LabeledContent("阈值",value:DutyOrbitExchange.n(s.metric.tolerance))
            LabeledContent("均值",value:DutyOrbitExchange.n(s.mean))
            LabeledContent("平均绝对值",value:DutyOrbitExchange.n(s.absoluteMean))
            LabeledContent("RMS",value:DutyOrbitExchange.n(s.rms))
            LabeledContent("P95",value:DutyOrbitExchange.n(s.p95))
            Text(DutySTK.stamp(s.worst)).font(.caption.monospacedDigit())
        } label: {
            VStack(alignment:.leading) {
                Text(s.metric.rawValue).font(.headline)
                Text("P95 \(DutyOrbitExchange.n(s.p95))  ·  最大 \(DutyOrbitExchange.n(s.maximum)) \(s.metric.unit)")
                    .font(.callout.monospacedDigit()).foregroundColor(s.failures > 0 ? DS.Palette.warning : Color.secondary)
            }
        }
    }
    private func detail(_ r: DutySTK.Difference) -> some View {
        DisclosureGroup {
            if let n = r.revolution { Text("报告圈次 \(n)") }
            if let t = r.localTime { Text("本地 " + DutySTK.stamp(t)).font(.caption) }
            DutyAuditMapLink(context:mapContext,row:r,pairs:result.inputs)
            ForEach(DutySTK.Metric.allCases.filter { r.residuals[$0] != nil }) { m in
                LabeledContent(m.rawValue,value:DutyOrbitExchange.n(r.residuals[m])+" "+m.unit)
                    .foregroundColor(r.outliers.contains(m) ? DS.Palette.warning : Color.primary)
            }
        } label: {
            VStack(alignment:.leading) {
                Text(DutySTK.stamp(r.time)).font(.caption.monospacedDigit())
                Text((r.referenceLine.map { "行 \($0) · " } ?? "")+r.status).font(.callout)
            }
        }
    }
}
