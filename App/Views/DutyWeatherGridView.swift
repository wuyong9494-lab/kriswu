import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct DutyWeatherGridView: View {
    let region: DutyImagingRegion?
    let swath: DutyImagingSwath?
    let date: Date
    @State private var scope = 0
    @State private var picking = false
    @State private var importing = false
    @State private var playing = false
    @State private var data: DutyWeatherGrid.Series?
    @State private var error: String?
    @State private var frame = 0
    @State private var layer = DutyWeatherGrid.Layer.total
    @State private var cloudLimit = 25.0
    @State private var filterCloud = false
    @State private var task: Task<Void,Never>?
    @Environment(\.scenePhase) private var phase
    private var boundary: [DutyGlobe.Point] {
        scope == 0 && region != nil ? (region?.vertices ?? []) : (swath?.boundary ?? [])
    }
    var body: some View {
        List {
            Section {
                if region != nil && swath != nil {
                    Picker("统计范围",selection:$scope) {
                        Text("目标区域").tag(0)
                        Text("成像条带").tag(1)
                    }.pickerStyle(.segmented).disabled(importing)
                        .onChange(of:scope) { _ in data = nil; playing = false; error = nil }
                } else {
                    Text(region != nil ? "目标区域" : "成像条带").font(.headline)
                }
                LabeledContent("分析时刻 UTC",value:DutySTK.stamp(date)).font(.caption.monospacedDigit())
                Button { playing = false; picking = true } label: {
                    Label(data == nil ? "导入本地气象格点" : "更换数据",systemImage:"square.and.arrow.down")
                }.disabled(importing)
                if importing { ProgressView("筛选区域内格点") }
                if let error { Text(error).foregroundStyle(DS.Palette.warning) }
            }
            if let data, data.frames.indices.contains(frame) {
                Section {
                    if let i = data.closest(to:date) {
                        Button("定位最近时次 · 均值 \(pct(data.frames[i].mean))") { playing = false; frame = i }
                    } else {
                        Text("分析时刻前后 30 分钟内无样本。下方仅供回看。").foregroundStyle(DS.Palette.warning)
                    }
                    readings(data.frames[frame])
                    if data.frames.count > 1 {
                        HStack {
                            Button { playing.toggle() } label: {
                                Image(systemName:playing ? "pause.fill" : "play.fill").frame(width:44,height:44)
                            }.buttonStyle(.borderless).accessibilityLabel(playing ? "暂停回看" : "按时次回看")
                            Slider(value:Binding(get:{ Double(frame) },set:{ playing = false; frame = Int($0.rounded()) }),
                                   in:0...Double(data.frames.count-1),step:1).accessibilityLabel("气象时次")
                        }
                    }
                } header: { Text(data.source + " · " + data.kind) }
                footer: { Text("显示边界内样本的算术平均，非面积占比。排除边界外记录 \(data.excluded) 行。缺测项不参与判断。") }
            }
            Section {
                DisclosureGroup("CSV 格式") {
                    Text("首行填写 forecast 或 observation，英文逗号后写来源。第二行填写以下表头。")
                    Text(DutyWeatherGrid.header).font(.footnote.monospaced()).textSelection(.enabled)
                    Text("可在表头末尾追加 ,snow_depth_cm 并在每行补上积雪深度（厘米），无数据留空。")
                    Text("使用 UTC、WGS84 纬度和经度、总云量百分比。分层云量、降水强度与能见度可留空，保留分隔符。文件只在本机处理。")
                }.font(.callout)
            }
        }
        .navigationTitle("区域气象").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented:$picking,allowedContentTypes:[.data]) { result in
            switch result {
            case let .success(url): load(url)
            case let .failure(err): error = err.localizedDescription
            }
        }
        .task(id:playing) {
            guard playing, let count = data?.frames.count, count > 1 else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds:900_000_000) } catch { return }
                frame = (frame+1) % count
            }
        }
        .onChange(of:phase) { if $0 != .active { playing = false } }
        .onDisappear { task?.cancel(); playing = false; importing = false }
    }
    private func pct(_ value: Double) -> String { String(format:"%.1f%%",value) }
    @ViewBuilder private func readings(_ snapshot: DutyWeatherGrid.Frame) -> some View {
        Text(DutySTK.stamp(snapshot.time)).font(.footnote.monospacedDigit())
        Picker("图层",selection:$layer) {
            ForEach(DutyWeatherGrid.Layer.allCases,id:\.self) { item in
                Text(item.rawValue).tag(item)
            }
        }.accessibilityIdentifier("duty.weatherGrid.layer")
        let available = snapshot.readings.compactMap { layer.value($0) }
        if let peak = available.max() {
            let upper = layer.unit == "%" ? 100 : peak
            GridCloudChart(frame:snapshot,points:boundary,layer:layer,upper:upper,threshold:filterCloud ? cloudLimit : nil)
            Text(String(format:"北向上 · 由暗至亮 0–%.1f %@ · %d 个缺测点以灰圈表示",
                        upper,layer.unit,snapshot.readings.count-available.count))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Label("该时次无\(layer.rawValue)数据",systemImage:"cloud.slash").foregroundStyle(.secondary)
        }
        Toggle("标记总云量达标格点",isOn:$filterCloud)
        if filterCloud {
            let count = snapshot.passing(cloudAtMost:cloudLimit)
            LabeledContent("总云量 ≤ \(Int(cloudLimit))%",value:"\(count) / \(snapshot.readings.count) 点")
            Slider(value:$cloudLimit,in:0...100,step:1)
                .accessibilityLabel("总云量上限")
                .accessibilityValue("\(Int(cloudLimit))%")
                .accessibilityIdentifier("duty.weatherGrid.cloudLimit")
            Text("绿圈标记达标格点。按总云量筛选，独立于当前图层。")
                .font(.caption).foregroundStyle(.secondary)
        }
        LabeledContent("总云量 · \(snapshot.readings.count) 个格点",value:pct(snapshot.mean))
        LabeledContent("低 / 中 / 高云量",value:[snapshot.average(\.low),snapshot.average(\.mid),snapshot.average(\.high)]
            .map { $0.map(pct) ?? "—" }.joined(separator:" / "))
        LabeledContent("降水强度",value:snapshot.average(\.precipitation).map { String(format:"%.2f mm/h",$0) } ?? "—")
        LabeledContent("能见度",value:snapshot.average(\.visibility).map { String(format:"%.2f km",$0) } ?? "—")
        LabeledContent("积雪深度",value:snapshot.average(\.snowDepth).map { String(format:"%.2f cm",$0) } ?? "—")
    }
    private func load(_ url: URL) {
        let polygon = boundary
        error = nil
        importing = true
        layer = .total
        data = nil
        task = Task {
            defer { importing = false }
            let work = Task.detached(priority:.userInitiated) {
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard url.isFileURL, try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else {
                    throw DutySTK.Issue("请选择本机 CSV 文件。")
                }
                let file = try FileHandle(forReadingFrom:url)
                defer { try? file.close() }
                return try DutyWeatherGrid.parse(file.read(upToCount:4_194_305) ?? Data(),polygon:polygon)
            }
            do {
                let series = try await withTaskCancellationHandler(operation:{ try await work.value },onCancel:{ work.cancel() })
                try Task.checkCancellation()
                frame = series.closest(to:date) ?? 0
                data = series
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private struct GridCloudChart: View {
    let frame: DutyWeatherGrid.Frame
    let points: [DutyGlobe.Point]
    let layer: DutyWeatherGrid.Layer
    let upper: Double
    let threshold: Double?
    var body: some View {
        Canvas { context,size in
            guard let anchor = points.first else { return }
            let ratio = cos(anchor.latitude * .pi/180)
            func x(_ p: DutyGlobe.Point) -> Double { (p.longitude-anchor.longitude).remainder(dividingBy:360)*ratio }
            let xs = points.map(x), ys = points.map(\.latitude)
            let w = (xs.max() ?? 0)-(xs.min() ?? 0), h = (ys.max() ?? 0)-(ys.min() ?? 0)
            let cx = (xs.min() ?? 0)+w/2, cy = (ys.min() ?? 0)+h/2
            let scale = min(Double(size.width-24)/max(w,1e-9),Double(size.height-24)/max(h,1e-9))
            func point(_ p: DutyGlobe.Point) -> CGPoint {
                CGPoint(x:size.width/2+(x(p)-cx)*scale,y:size.height/2+(cy-p.latitude)*scale)
            }
            var line = Path()
            line.move(to:point(anchor))
            for p in points.dropFirst() { line.addLine(to:point(p)) }
            line.closeSubpath()
            context.stroke(line,with:.color(.cyan),lineWidth:1.5)
            let r = max(1.5,min(7,54/sqrt(Double(frame.readings.count))))
            for cell in frame.readings {
                let center = point(cell.location)
                let dot = Path(ellipseIn:CGRect(x:center.x-r,y:center.y-r,width:r*2,height:r*2))
                if let value = layer.value(cell) {
                    context.fill(dot,with:.color(Color(white:0.28+0.72*value/max(upper,1e-12))))
                } else {
                    context.stroke(dot,with:.color(.gray),lineWidth:1.3)
                }
                if let threshold, cell.cloud <= threshold {
                    let ring = Path(ellipseIn:CGRect(x:center.x-r-2,y:center.y-r-2,width:r*2+4,height:r*2+4))
                    context.stroke(ring,with:.color(.green),lineWidth:1.3)
                }
            }
        }
        .frame(height:215).background(Color(red:0.04,green:0.10,blue:0.18),in:RoundedRectangle(cornerRadius:15))
        .accessibilityLabel("气象格点图，\(layer.rawValue)")
    }
}
