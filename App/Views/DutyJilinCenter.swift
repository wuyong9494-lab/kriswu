import SwiftUI

struct DutyJilinFilter {
    enum Order: String, CaseIterable {
        case original = "目录顺序", altitude = "平均高度", epoch = "最近历元", inclination = "轨道倾角", number = "NORAD 编号"
    }
    var series = ""
    var plane = 0
    var usable = false
    var order = Order.original
    func apply(_ list: [DutyJilin.Entry],start:Date,view:DutyJilin.Snapshot?) -> [DutyJilin.Entry] {
        let filtered = list.filter { entry in
            (series.isEmpty || entry.series == series) && (plane == 0 || view?.groups[entry.id] == plane)
                && (!usable || entry.eligible(start))
        }
        switch order {
        case .original: return filtered
        case .altitude: return filtered.sorted { $0.meanAltitudeKM > $1.meanAltitudeKM }
        case .epoch: return filtered.sorted { $0.epoch > $1.epoch }
        case .inclination: return filtered.sorted { $0.model.catalogAngles.inc > $1.model.catalogAngles.inc }
        case .number: return filtered.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        }
    }
}

struct DutyJilinFilterBar: View {
    @Binding var filter: DutyJilinFilter
    let entries: [DutyJilin.Entry]
    let view: DutyJilin.Snapshot?
    var body: some View {
        Section {
            HStack {
                Menu {
                    Picker("系列",selection:$filter.series) {
                        Text("全部系列").tag("")
                        ForEach(Set(entries.map(\.series)).sorted(),id:\.self) { Text($0).tag($0) }
                    }
                    Picker("估计轨道组",selection:$filter.plane) {
                        Text("全部轨道组").tag(0)
                        ForEach(Set(view?.groups.values.map { $0 } ?? []).sorted(),id:\.self) { n in
                            Text("估计组 \(n) · \(view?.groups.values.filter { $0 == n }.count ?? 0) 颗").tag(n)
                        }
                    }
                    Toggle("仅可预报",isOn:$filter.usable)
                    Button("清除筛选") { filter = .init() }
                } label: {
                    Label(title,systemImage:"line.3.horizontal.decrease.circle")
                }.accessibilityIdentifier("duty.catalog.filter")
                Spacer()
                Menu {
                    Picker("排序",selection:$filter.order) {
                        ForEach(DutyJilinFilter.Order.allCases,id:\.rawValue) { Text($0.rawValue).tag($0) }
                    }
                } label: { Label(filter.order.rawValue,systemImage:"arrow.up.arrow.down") }
                .accessibilityIdentifier("duty.catalog.order")
            }.font(.subheadline.weight(.medium)).buttonStyle(.borderless)
        }
    }
    var title: String {
        var parts = [String]()
        if !filter.series.isEmpty { parts.append(filter.series) }
        if filter.plane != 0 { parts.append("组 \(filter.plane)") }
        if filter.usable { parts.append("可预报") }
        return parts.isEmpty ? "全部系列" : parts.joined(separator:" · ")
    }
}

struct DutyJilinHeader: View {
    let data: DutySatelliteCatalog.Snapshot
    let time: Date
    let view: DutyJilin.Snapshot?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.firstTextBaseline) {
                Text("\(data.usable(at:time).count)").font(.system(.largeTitle,design:.rounded,weight:.bold)).monospacedDigit()
                Text("/ \(data.items.count) 颗").font(.headline)
                Spacer()
                Text("已命名且可预报").font(.subheadline)
            }
            if let view, !view.fixes.isEmpty {
                ZStack {
                    DutyGlobeTexture.daylight.resizable().opacity(0.57)
                    Canvas { ctx,size in
                        for p in view.fixes.values {
                            let x = CGFloat((p.point.longitude+180)/360)*size.width
                            let y = CGFloat((90-p.point.latitude)/180)*size.height
                            let dot = Path(ellipseIn:CGRect(x:x-2.75,y:y-2.75,width:5.5,height:5.5))
                            ctx.fill(dot,with:.color(.cyan))
                            ctx.stroke(dot,with:.color(.white),lineWidth:0.8)
                        }
                    }
                }.aspectRatio(2,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:12))
                    .accessibilityElement(children:.ignore).accessibilityLabel("起点星下点分布，共 \(view.fixes.count) 颗")
                Text("起点星下点 \(view.fixes.count) 颗 · 估计轨道组 \(view.count) 组").font(.subheadline.bold())
                Text("按同一时刻轨道面夹角 ≤ 2° 分组。临时编号单列，分组仅供分析。").font(.caption)
            } else if view == nil { ProgressView().tint(.white) }
            else { Text("当前时刻无可用星位，请核对历元和地球定向表。").font(.footnote) }
        }.foregroundStyle(.white).padding(16)
            .listRowInsets(EdgeInsets()).listRowBackground(LinearGradient(colors:[Color(red:0.055,green:0.12,blue:0.25),Color(red:0.10,green:0.23,blue:0.38)],startPoint:.topLeading,endPoint:.bottomTrailing))
            .accessibilityIdentifier("duty.catalog.summary")
    }
}

@MainActor
struct DutyJilinProfile: View {
    @EnvironmentObject private var store: AppStore
    let item: DutyJilin.Entry
    let profile: DutyJilin.Profile?
    let entries: [DutyJilin.Entry]
    let view: DutyJilin.Snapshot?
    let versions: [DutyJilin.Version]
    let time: Date
    let table: DutyPrecision.Table?
    let stations: [DutyGlobe.Station]
    let isPublic: Bool
    @State private var archive = false
    @State private var site = 0
    @State private var query: Int?
    @State private var pass: DutyGlobeAccess.Window?
    @State private var error: String?

    var body: some View {
        Section {
            Text(profile?.alias ?? item.display).font(.title3.bold())
            Text(item.name).foregroundStyle(.secondary)
            LabeledContent("NORAD",value:item.id)
            if let id = item.internationalID { LabeledContent("国际编号",value:id) }
            if isPublic {
                LabeledContent("发射日 UTC",value:profile.flatMap { $0.launch.isEmpty ? nil : $0.launch } ?? "待提供")
                LabeledContent("载荷",value:profile.flatMap { $0.payload.isEmpty ? nil : $0.payload } ?? "待提供")
            }
            LabeledContent("历元 UTC",value:DutySTK.stamp(item.epoch))
            let angles = item.model.catalogAngles
            LabeledContent("倾角 · 升交点赤经",value:String(format:"%.4f° · %.4f°",angles.inc,angles.node))
            LabeledContent("偏心率",value:String(format:"%.7f",angles.eccentricity))
            LabeledContent("平均高度 · 周期",value:String(format:"%.1f km · %.2f 分",item.meanAltitudeKM,item.period))
        }
        if let view, let fix = view.fixes[item.id] {
            Section("预报起点 · \(DutySTK.stamp(time)) UTC") {
                LabeledContent("星下点",value:String(format:"%.5f°, %.5f°",fix.point.latitude,fix.point.longitude))
                LabeledContent(fix.direction,value:String(format:"%.2f km · %.4f km/s",fix.point.altitude,sqrt((fix.velocity*fix.velocity).sum())))
                Text("地固速度 · "+(table?.status(at:time) ?? "未提供地球定向，采用近似转换")).font(.caption).foregroundStyle(.secondary)
                if view.fixes.count > 1 { relatives(view) }
            }
        }
        if !stations.isEmpty && item.eligible(time) { access }
        else if stations.isEmpty {
            Text("先在地球上选点或载入地面站，即可在这里查询下一次过境。").font(.footnote)
        }
        if isPublic {
            Section("本机记录") {
                let history = DutyJilin.changes(versions,id:item.id)
                if history.count > 1 {
                    DisclosureGroup("历元变化 · \(history.count) 期") {
                        ForEach(history,id:\.epoch) { e in
                            VStack(alignment:.leading) {
                                Text(DutySTK.stamp(e.epoch)+" UTC").font(.subheadline.monospacedDigit())
                                Text(String(format:"平均 %.2f km · 倾角 %.4f°",e.meanAltitudeKM,e.model.catalogAngles.inc)).font(.caption)
                            }
                        }
                    }
                } else { Text("下一次根数更新后可查看历元变化。").font(.footnote) }
                if DutyPlannerDrafts.scope(store) != nil {
                    Button("本星 STK 对账记录") { archive = true }
                        .sheet(isPresented:$archive) { DutyAuditArchiveView(catalogID:item.id) }
                }
            }
        }
    }

    private func relatives(_ snapshot: DutyJilin.Snapshot) -> some View {
        let pairs = snapshot.relatives(of:item.id)
        let names = Dictionary(uniqueKeysWithValues:entries.map { ($0.id,$0.display) })
        return NavigationLink("相对位置 · \(pairs.count) 颗") {
            List {
                Section("同一时刻 · 按星间直线距离排序") {
                    ForEach(pairs) { pair in
                        VStack(alignment:.leading,spacing:5) {
                            Text(names[pair.id] ?? pair.id).font(.headline)
                            Text(String(format:"%.2f km · 轨道面夹角 %.3f°",pair.rangeKM,pair.planeAngle))
                            if let v = pair.changeKMS {
                                Text(String(format:"距离变化率 %+.4f km/s",v)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.appList().navigationTitle("相对位置")
        }
    }

    private var access: some View {
        Section("未来 24 小时 · 地平线以上") {
            Picker("地面点",selection:$site) {
                ForEach(stations.indices,id:\.self) { i in Text(stations[i].name).tag(i) }
            }.onChange(of:site) { _ in query = nil; pass = nil; error = nil }
            Button("计算最近过境") { pass = nil; error = nil; query = site }.disabled(query != nil)
            if query != nil { ProgressView() }
            if let error { Text(error).font(.footnote) }
            if let pass {
                LabeledContent(pass.clippedStart ? "起点已可见" : "进入",value:DutySTK.stamp(pass.start))
                LabeledContent(String(format:"最高 %.2f°",pass.elevation),value:DutySTK.stamp(pass.peak))
                LabeledContent(pass.clippedEnd ? "截止仍可见" : "离开",value:DutySTK.stamp(pass.end))
                Text("UTC · 几何过境，未计地形和载荷限制").font(.footnote)
            }
        }.task(id:query) {
            guard let i = query, stations.indices.contains(i) else { return }
            let station = stations[i], date = time, entry = item, eop = table
            let task = Task.detached(priority:.userInitiated) {
                let data = try DutySatelliteCatalog.forecast([entry],from:date,orientation:eop)
                return try DutyGlobeAccess.solve(tracks:data.tracks,stations:[station],interval:date...date.addingTimeInterval(86400),minimum:0)
            }
            do {
                let report = try await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
                guard !Task.isCancelled, query == i else { return }
                pass = report.windows.first
                if pass == nil { error = report.unavailable.isEmpty ? "此时段无可见窗口。" : "轨道覆盖不足。" }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            if !Task.isCancelled { query = nil }
        }
    }
}
