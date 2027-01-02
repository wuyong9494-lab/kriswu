import SwiftUI

@MainActor
struct DutyEphemerisChangeResult: View {
    typealias D = DutyEphemerisChange
    let report:D.Report
    private let entries: [Entry]
    @State private var mode = 0
    @State private var query = ""
    @State private var sort = Order.position

    private enum Order: String, CaseIterable {
        case position = "位置差", access = "过境峰值偏移", imaging = "成像中心偏移", roll = "侧摆变化"
    }

    private struct Entry: Identifiable {
        let row:D.Change
        let largest:Double?
        let review:Bool
        var id:String { row.id }
        func value(_ key:Order) -> Double? {
            switch key {
            case .position: return largest
            case .access: return row.accessShift
            case .imaging: return row.imagingShift
            case .roll: return row.rollShift
            }
        }
    }

    init(report:D.Report) {
        self.report = report
        entries = report.rows.map {
            Entry(row:$0,largest:$0.maximum?.distance,review:$0.needsReview)
        }.sorted {
            if $0.largest == $1.largest { return $0.id < $1.id }
            return ($0.largest ?? -1) > ($1.largest ?? -1)
        }
    }

    private var filtered:[Entry] {
        let matches = entries.filter { item in
            let r = item.row
            if mode == 1 && !item.review { return false }
            if mode == 2 && r.status != .onlyOld && r.status != .onlyNew { return false }
            return query.isEmpty || r.id.contains(query) || r.old?.matches(query) == true || r.new?.matches(query) == true
        }
        if sort == .position { return matches }
        let values = matches.map { ($0, $0.value(sort).map { abs($0) } ?? -1) }
        return values.sorted { lhs,rhs in
            lhs.1 == rhs.1 ? lhs.0.id < rhs.0.id : lhs.1 > rhs.1
        }.map { $0.0 }
    }

    var body: some View {
        List {
            summary
            Section {
                Picker("卫星范围",selection:$mode) {
                    Text("全部").tag(0)
                    Text("数据待核").tag(1)
                    Text("仅一期有").tag(2)
                }.pickerStyle(.segmented)
                if let observation = report.observation {
                    Picker("按最大绝对值排序",selection:$sort) {
                        ForEach(Order.allCases,id:\.self) { key in
                            if key == .position || key == .access || observation.imaging != nil {
                                Text(key.rawValue).tag(key)
                            }
                        }
                    }.accessibilityIdentifier("duty.changes.sort")
                    if sort != .position {
                        Text("取同星重叠且完整配对的窗口，保留差值方向。时间正值表示推迟，侧摆以右为正。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                let items = filtered
                if items.isEmpty { Text("暂无匹配项").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    NavigationLink {
                        DutyEphemerisChangeDetail(item:item.row,report:report)
                    } label: {
                        line(item)
                    }
                }
            } header: {
                Text("逐星查看 · 按采样距离最大值排序")
            }
        }
        .appList()
        .searchable(text:$query,prompt:"卫星名称或 NORAD 编号")
        .navigationTitle("星历差异")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
    }

    private var summary: some View {
        Section {
            VStack(alignment:.leading,spacing:7) {
                Text("已对比 \(report.computed) / \(entries.count) 颗").font(.title2.bold())
                Text("缺项或配对待核 \(report.needsReview) 颗").font(.callout.weight(.medium))
                    .foregroundStyle(report.needsReview == 0 ? DS.Palette.info : DS.Palette.warning)
                if let delta = entries.first?.largest {
                    Text("采样最大距离 "+metres(delta)).font(.callout.monospacedDigit())
                }
                if report.rejectedA+report.rejectedB > 0 {
                    Text("未能读入 A \(report.rejectedA) 条，B \(report.rejectedB) 条。目录缺项可能影响结果。")
                        .foregroundStyle(DS.Palette.warning).font(.footnote)
                }
            }.padding(.vertical,4)
            DisclosureGroup("来源与计算条件 · UTC") {
                Text("A  "+report.reference)
                Text("B  "+report.candidate)
                Text("起  "+DutySTK.stamp(report.range.lowerBound))
                Text("止  "+DutySTK.stamp(report.range.upperBound))
                if let o = report.observation {
                    let p = o.site.point
                    Text(o.site.name+String(format:" · %.6f°, %.6f° · %.1f m",p.latitude,p.longitude,p.altitude*1000))
                    Text(String(format:"过境仰角 ≥ %.2f°",o.minimum))
                    if let l = o.imaging {
                        Text(String(format:"左摆 ≤ %.2f° · 右摆 ≤ %.2f° · 俯仰 ≤ %.2f° · 太阳 ≥ %.2f°",
                                    l.left,l.right,l.pitch,l.sun))
                    }
                    Text(report.earth)
                }
            }.font(.subheadline.monospacedDigit())
            OrbitSave(title:"导出对比与窗口明细",name:"Ephemeris-Changes",formats:["xlsx"]) { [report] _ in
                try WuMindXLSXExporter.makeWorkbook(sheets:D.sheets(report))
            }
        } footer: {
            Text("B 减 A，每分钟采样。两期预报之间的差异不能代表真实轨道误差或成像成功率。")
        }
    }

    private func line(_ item:Entry) -> some View {
        let row = item.row
        return VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline) {
                Text(row.name).font(.headline)
                Spacer()
                if let d = item.value(sort) {
                    Text(sort == .position ? metres(d) : String(format:sort == .roll ? "%+.3f°" : "%+.3f s",d))
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                } else { Text("—").foregroundStyle(.secondary) }
            }
            HStack {
                Text("NORAD "+item.id).foregroundStyle(.secondary)
                if item.review {
                    Text(row.status == .computed ? "需核对" : row.status.rawValue).foregroundStyle(DS.Palette.warning)
                }
                if let groups = row.imaging {
                    Text("成像 \(groups.count) 组").foregroundStyle(.secondary)
                } else if let groups = row.access {
                    Text("过境 \(groups.count) 组").foregroundStyle(.secondary)
                }
            }.font(.footnote)
        }.padding(.vertical,4)
    }
}

private func metres(_ n:Double) -> String {
    if abs(n) >= 10_000 { return String(format:"%.3f km",n/1000) }
    return String(format:"%.2f m",n)
}

private struct DutyEphemerisChangeDetail: View {
    typealias D = DutyEphemerisChange
    let item:D.Change
    let report:D.Report

    var body: some View {
        List {
            Section {
                Text(item.name).font(.headline)
                if let note = item.note {
                    Label(note,systemImage:"exclamationmark.triangle").foregroundStyle(DS.Palette.warning)
                }
                if let diff = item.ageDifference {
                    Text(String(format:"B 与 A 的根数历元相差 %+.3f h",diff/3600))
                        .font(.subheadline.monospacedDigit())
                    if diff < 0 {
                        Text("B 的历元更早，可返回交换两期目录。").font(.footnote).foregroundStyle(DS.Palette.warning)
                    }
                }
                DisclosureGroup("根数历元与来源 · UTC") {
                    entry(item.old,tag:"A",source:report.reference)
                    entry(item.new,tag:"B",source:report.candidate)
                }
            } header: {
                Text("NORAD "+item.id+" · "+item.status.rawValue)
            }
            if item.samples.count > 1, let maximum = item.maximum, let rms = item.rms {
                DutyEphemerisChangeTrend(item:item,peak:maximum,rms:rms)
            }
            if let events = item.access {
                DutyEphemerisChangeRows(events:events,title:"目标过境变化")
            }
            if let events = item.imaging {
                DutyEphemerisChangeRows(events:events,title:"成像几何窗口变化")
            }
        }
        .appList()
        .navigationTitle(report.observation?.site.name ?? "位置差趋势")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
    }

    @ViewBuilder private func entry(_ e:D.Entry?,tag:String,source:String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(tag+"  "+source).font(.subheadline.weight(.medium))
            if let e {
                Text(e.name+" · "+e.id+" · "+e.format)
                if let code = e.internationalID { Text("国际编号 "+code) }
                Text("历元 "+DutySTK.stamp(e.epoch))
                DisclosureGroup("根数原文") {
                    Text(e.original).font(.caption.monospaced()).textSelection(.enabled)
                }
            } else {
                Text("本期缺少该编号").foregroundStyle(.secondary)
            }
        }.font(.footnote.monospacedDigit())
    }
}

private struct DutyEphemerisChangeTrend: View {
    typealias D = DutyEphemerisChange
    let item:D.Change
    let peak:D.Sample
    let rms:Double
    @State private var axis = 0
    @State private var selection:Int?

    private var index:Int {
        selection ?? item.samples.firstIndex(where:{ $0.date == peak.date }) ?? 0
    }

    var body: some View {
        Section {
            HStack(alignment:.top,spacing:18) {
                metric("采样最大距离",peak.distance)
                metric("距离 RMS",rms)
            }
            Picker("位置差分量",selection:$axis) {
                Text("距离").tag(0)
                Text("径向").tag(1)
                Text("沿轨").tag(2)
                Text("法向").tag(3)
            }.pickerStyle(.segmented)
            let selected = item.samples[index]
            VStack(spacing:8) {
                Text(DutySTK.stamp(selected.date)).font(.footnote.monospacedDigit())
                plot
                Slider(value:Binding(get:{Double(index)},set:{ selection = Int($0.rounded()) }),
                       in:0...Double(item.samples.count-1),step:1)
                .accessibilityLabel("采样时刻")
                .accessibilityValue(DutySTK.stamp(selected.date)+" · "+metres(value(selected)))
                LabeledContent("距离",value:metres(selected.distance))
                LabeledContent("R 径向",value:metres(selected.radial))
                LabeledContent("T 沿轨",value:metres(selected.along))
                LabeledContent("N 法向",value:metres(selected.normal))
            }.font(.callout.monospacedDigit()).padding(.vertical,4)
            Button("回到最大距离时刻") { selection = nil }.disabled(selected.date == peak.date)
            OrbitSave(title:"导出本星位置差",name:"RTN-"+item.id,formats:["csv"]) { [item] _ in
                DutyOrbitExchange.csv(D.samples(item))
            }
        } header: {
            Text("位置差 · B 减 A · UTC")
        } footer: {
            Text("同一时刻在 TEME 系计算。以 A 的向外径向 R、沿轨 T、角动量方向 N 为正，采样间隔 60 秒。")
        }
    }

    private func metric(_ title:String,_ v:Double) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(metres(v)).font(.headline.monospacedDigit())
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func value(_ point:D.Sample) -> Double {
        switch axis {
        case 1: return point.radial
        case 2: return point.along
        case 3: return point.normal
        default: return point.distance
        }
    }

    private var plot: some View {
        let data = item.samples.map(value)
        let cursor = index
        let high = max(data.max() ?? 0,0)
        let low = min(data.min() ?? 0,0)
        let span = max(high-low,1e-12)
        let tint = DS.Palette.accent
        return VStack(alignment:.leading,spacing:4) {
            Text(metres(high)).font(.caption2).foregroundStyle(.secondary)
            Canvas { context,size in
                let w = size.width, h = size.height
                func p(_ i:Int,_ y:Double) -> CGPoint {
                    CGPoint(x:w*CGFloat(i)/CGFloat(data.count-1),y:h*CGFloat((high-y)/span))
                }
                var axes = Path()
                axes.move(to:p(0,0))
                axes.addLine(to:p(data.count-1,0))
                axes.move(to:p(cursor,low))
                axes.addLine(to:p(cursor,high))
                context.stroke(axes,with:.color(.secondary.opacity(0.55)),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                var curve = Path()
                curve.move(to:p(0,data[0]))
                for i in 1..<data.count { curve.addLine(to:p(i,data[i])) }
                context.stroke(curve,with:.color(tint),lineWidth:2)
                let dot = p(cursor,data[cursor])
                context.fill(Path(ellipseIn:CGRect(x:dot.x-5,y:dot.y-5,width:10,height:10)),with:.color(tint))
            }.frame(height:124).padding(5).accessibilityHidden(true)
            Text(metres(low)).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
