import SwiftUI

@MainActor
struct DutyJilinHeatmap: View {
    typealias Grid = DutyJilin.Coverage
    @Environment(\.dismiss) private var dismiss
    let entries: [DutyJilin.Entry]
    let start: Date
    let orientation: DutyPrecision.Table?
    let origin: DutySatelliteCatalog.Origin
    @State private var hours = 3
    @State private var angle = ""
    @State private var step = 60
    @State private var running = false
    @State private var map: Grid?
    @State private var failure: String?
    @State private var index: Int?
    @State private var mode = 0
    @FocusState private var editing: Bool

    private var limit: Double? {
        guard let number = Double(angle.replacingOccurrences(of:",",with:".")), (0...90).contains(number) else { return nil }
        return number
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent(origin.title,value:"\(entries.count) 颗")
                    Text(DutySTK.stamp(start)+" UTC").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    HStack {
                        Text("最大离轴角")
                        TextField("0–90",text:$angle).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .focused($editing).accessibilityLabel("最大离轴角").accessibilityIdentifier("duty.coverage.angle")
                        Text("°")
                    }
                    Picker("时长",selection:$hours) {
                        ForEach([1,3,6,12,24],id:\.self) { Text("\($0) 小时").tag($0) }
                    }
                    Picker("时间采样",selection:$step) {
                        ForEach([15,30,60,120],id:\.self) { Text("\($0) 秒").tag($0) }
                    }
                } footer: {
                    Text("按输入的离轴上限估算 5° 网格中心的几何可见性。未计姿态、视场、光照、云量及地形约束。短窗口可能漏采，结果不能当作成像计划。")
                }.disabled(running)
                Section {
                    Button {
                        editing = false
                        running.toggle()
                    } label: {
                        HStack {
                            if running { ProgressView() }
                            Text(running ? "正在计算 · 点此取消" : "计算全球覆盖")
                        }
                    }.disabled(limit == nil).accessibilityIdentifier("duty.coverage.run")
                    if let failure { Text(failure).foregroundStyle(DS.Palette.warning) }
                }
                if let map { results(map) }
            }
            .appList().scrollDismissesKeyboard(.interactively)
            .navigationTitle("全球覆盖与重访").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
            .onChange(of:angle) { _ in reset() }
            .onChange(of:hours) { _ in reset() }
            .onChange(of:step) { _ in reset() }
            .task(id:running) { if running { await calculate() } }
        }.privacySensitive()
    }
    private func reset() { map = nil; failure = nil; index = nil }
    private func calculate() async {
        reset()
        guard let limit else { running = false; return }
        let group = entries, date = start, length = hours, seconds = step, table = orientation
        let task = Task.detached(priority:.userInitiated) {
            try DutyJilin.heatmap(group,start:date,hours:length,angle:limit,step:seconds,table:table)
        }
        do {
            let output = try await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
            guard !Task.isCancelled else { return }
            map = output
            index = output.cells.firstIndex(where:{ $0.count > 0 }) ?? 0
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        if !Task.isCancelled { running = false }
    }
    @ViewBuilder private func results(_ grid: Grid) -> some View {
        Section {
            LabeledContent("纬度加权覆盖估算",value:String(format:"%.2f%%",grid.weighted)).font(.headline)
            Picker("显示方式",selection:$mode) {
                Text("可见段数").tag(0)
                Text("平均重访").tag(1)
                Text("最长空档").tag(2)
            }.pickerStyle(.segmented)
            raster(grid).listRowInsets(EdgeInsets())
            if let index,grid.cells.indices.contains(index) {
                let location = Grid.point(index),cell = grid.cells[index]
                LabeledContent("网格中心",value:String(format:"%.1f°, %.1f°",location.latitude,location.longitude))
                LabeledContent("可见段数",value:String(cell.count))
                LabeledContent("平均重访",value:cell.meanSpacing.map { String(format:"%.1f 分",$0/60) } ?? "不足两段")
                LabeledContent("最长空档",value:String(format:"%.1f 分",cell.maximumGap/60))
                if let date = cell.first { LabeledContent("首次 UTC",value:DutySTK.stamp(date)) }
                if let date = cell.last { LabeledContent("末次 UTC",value:DutySTK.stamp(date)) }
            }
            OrbitSave(title:"保存全部网格",name:"Coverage-UTC",formats:["csv"]) { [grid] _ in
                DutyOrbitExchange.csv(grid.table)
            }
        } footer: {
            Text("拖动查看网格。连续采样命中合并为一段，多星同时命中只计一次。重访按相邻段起点间隔计算，最长空档含时段两端，分辨率受采样间隔限制。")
        }
    }
    private func raster(_ grid: Grid) -> some View {
        let cells = grid.cells
        let values: [Double?] = cells.map { cell in
            if mode == 0 { return cell.count == 0 ? nil : Double(cell.count) }
            if mode == 1 { return cell.meanSpacing.map { $0/60 } }
            return cell.maximumGap/60
        }
        let high = values.compactMap { $0 }.max() ?? 0
        return VStack(spacing:8) {
            GeometryReader { geo in
                ZStack {
                    Color.black
                    DutyGlobeTexture.daylight.resizable().opacity(0.5)
                    Canvas { ctx,size in
                        let w = size.width/72, h = size.height/36
                        for (i,value) in values.enumerated() {
                            guard let value else { continue }
                            let v = high > 0 ? value/high : 0
                            let rect = CGRect(x:CGFloat(i%72)*w,y:CGFloat(i/72)*h,width:w,height:h)
                            ctx.fill(Path(rect),with:.color(Color(hue:0.55-v*0.47,saturation:0.88,brightness:1).opacity(0.78)))
                        }
                        if let index {
                            let rect = CGRect(x:CGFloat(index%72)*w,y:CGFloat(index/72)*h,width:w,height:h)
                            ctx.stroke(Path(rect),with:.color(.white),lineWidth:2)
                        }
                    }
                }.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { drag in
                        let x = min(71,max(0,Int(drag.location.x*72/max(1,geo.size.width))))
                        let y = min(35,max(0,Int(drag.location.y*36/max(1,geo.size.height))))
                        index = y*72+x
                    })
            }.aspectRatio(2,contentMode:.fit).accessibilityElement(children:.ignore)
                .accessibilityLabel("全球网格").accessibilityValue("\((index ?? 0)+1) / 2592")
                .accessibilityAdjustableAction { direction in
                    index = max(0,min(2591,(index ?? 0)+(direction == .increment ? 1 : -1)))
                }
            HStack {
                Text(mode == 0 ? "1 段" : "0 分")
                LinearGradient(colors:[.cyan,.green,.yellow,.orange],startPoint:.leading,endPoint:.trailing)
                    .frame(height:5).clipShape(Capsule())
                Text(mode == 0 ? "\(Int(high)) 段" : String(format:"%.1f 分",high))
            }.font(.caption.monospacedDigit()).padding(.horizontal)
            if mode != 2 { Text(mode == 0 ? "底图色为未命中" : "底图色为不足两段").font(.caption) }
        }.padding(.bottom,8)
    }
}
