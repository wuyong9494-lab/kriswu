import SwiftUI

/// Compare the actual candidates currently in the results, without recalculating
/// with a different set of constraints or treating missing values as zero.
struct ImagingComparison: View {
    typealias Candidate = DutyImaging.Candidate
    let rows: [Candidate]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var fontSize
    @State private var left = 0
    @State private var right = 1

    var body: some View {
        NavigationStack {
            ScrollView {
                if rows.indices.contains(left), rows.indices.contains(right) {
                    analysis(rows[left],rows[right])
                        .frame(maxWidth:DS.readableWidth).padding().frame(maxWidth:.infinity)
                }
            }
            .background(AppBackground())
            .navigationTitle("机会对比").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("duty.imaging.compare.done")
                }
            }
        }.privacySensitive()
    }

    private func analysis(_ a:Candidate,_ b:Candidate) -> some View {
        VStack(alignment:.leading,spacing:16) {
            VStack(spacing:10) {
                choose(first:true)
                Divider()
                choose(first:false)
            }.card()
            VStack(alignment:.leading,spacing:6) {
                let delta = b.instant.timeIntervalSince(a.instant)
                Text("B 相对 A").font(.subheadline.weight(.medium))
                Text(delta == 0 ? "同时到达" : (delta > 0 ? "晚 " : "早 ") + imagingDuration(abs(delta)))
                    .font(.system(.title,design:.rounded,weight:.bold))
                let extra = b.duration-a.duration
                Text(String(format:"窗口时长 %+.2f 秒  ·  离轴角 %+.3f°",extra,b.best.offNadir-a.best.offNadir))
                    .font(.subheadline.monospacedDigit())
                if a.target.name != b.target.name {
                    Text("目标点不同，时间差不代表重访间隔。").font(.caption)
                }
            }.foregroundStyle(.white).frame(maxWidth:.infinity,alignment:.leading).padding()
                .background(LinearGradient(colors:[Color(red:0.04,green:0.13,blue:0.24),
                                                   Color(red:0.08,green:0.29,blue:0.43)],
                                           startPoint:.topLeading,endPoint:.bottomTrailing),
                            in:RoundedRectangle(cornerRadius:20))
            VStack(spacing:12) {
                values("几何条件","A","B").font(.headline)
                Divider()
                values("侧摆",a.best.rollText,b.best.rollText)
                values("俯仰",a.best.pitchText,b.best.pitchText)
                values("目标入射角",angle(a.best.incidence),angle(b.best.incidence))
                values("太阳高度",angle(a.best.sunElevation),angle(b.best.sunElevation))
                values("斜距",number(a.best.range,"km"),number(b.best.range,"km"))
                values("时长",imagingDuration(a.duration),imagingDuration(b.duration))
                values("星下点速度",number(a.groundSpeed,"km/s"),number(b.groundSpeed,"km/s"))
            }.font(.subheadline.monospacedDigit()).card()
            VStack(spacing:12) {
                values("载荷与地形","A","B").font(.headline)
                Divider()
                values("幅宽",number(a.width,"km"),number(b.width,"km"))
                values("地面采样",number(a.groundSampleM,"m"),number(b.groundSampleM,"m"))
                values("区域覆盖",number(a.swath?.coveragePercent,"%"),number(b.swath?.coveragePercent,"%"))
                values("光轴偏差",number(a.pointing?.offset,"°"),number(b.pointing?.offset,"°"))
                values("对星视线",a.terrain?.visibility.rawValue ?? "—",b.terrain?.visibility.rawValue ?? "—")
                values("直射光",a.terrain?.sunlight.rawValue ?? "—",b.terrain?.sunlight.rawValue ?? "—")
                Text("均取各自最小离轴时刻。横线表示缺少输入或无法计算。")
                    .font(.caption).foregroundStyle(.secondary)
            }.font(.subheadline.monospacedDigit()).card()
        }
    }

    private func angle(_ value:Double) -> String { String(format:"%.3f°",value) }
    private func number(_ value:Double?,_ unit:String) -> String {
        value.map { String(format:"%.3f",$0) + " " + unit } ?? "—"
    }
    @ViewBuilder private func values(_ title:String,_ a:String,_ b:String) -> some View {
        if fontSize.isAccessibilitySize {
            VStack(alignment:.leading,spacing:5) {
                Text(title).fontWeight(.semibold)
                Text("A  " + a)
                Text("B  " + b)
            }.frame(maxWidth:.infinity,alignment:.leading)
        } else {
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(title).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                Text(a).frame(maxWidth:.infinity,alignment:.trailing)
                Text(b).frame(maxWidth:.infinity,alignment:.trailing)
            }
        }
    }
    private func choose(first:Bool) -> some View {
        let item = rows[first ? left : right]
        return NavigationLink {
            ImagingChoiceList(rows:rows,index:first ? $left : $right,other:first ? right : left)
        } label: {
            HStack {
                Text(first ? "A" : "B").font(.headline)
                    .frame(width:34,height:34).background(.tint.opacity(0.12),in:Circle())
                VStack(alignment:.leading,spacing:2) {
                    Text(item.track).font(.headline)
                    Text(item.target.name).font(.subheadline).foregroundStyle(.secondary)
                    Text(imagingDate(item.instant)).font(.footnote.monospacedDigit())
                }
                Spacer()
                Image(systemName:"chevron.right")
            }
        }.accessibilityIdentifier(first ? "duty.imaging.compare.a" : "duty.imaging.compare.b")
    }
}

private struct ImagingChoiceList: View {
    let rows: [DutyImaging.Candidate]
    @Binding var index: Int
    let other: Int
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let filtered = rows.indices.filter { i in
            i != other && (search.isEmpty || rows[i].track.localizedStandardContains(search) ||
                            rows[i].target.name.localizedStandardContains(search))
        }
        List {
            if filtered.isEmpty { Text("没有匹配的机会。").foregroundStyle(.secondary) }
            ForEach(filtered,id:\.self) { i in
                Button {
                    index = i
                    dismiss()
                } label: {
                    VStack(alignment:.leading,spacing:5) {
                        HStack { Text(rows[i].track).font(.headline); if index == i { Image(systemName:"checkmark") } }
                        Text(rows[i].target.name).font(.subheadline).foregroundStyle(.secondary)
                        Text(imagingDate(rows[i].instant) + " · " + rows[i].best.rollText).font(.footnote.monospacedDigit())
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.appList().searchable(text:$search,prompt:"查找卫星或目标点").navigationTitle("选择机会")
    }
}

struct ImagingRouteSummary: View {
    let route: DutyImagingRoute
    let report: DutyImaging.Report
    let pick: (DutyImaging.Candidate) -> Void
    @State private var current = 0

    var body: some View {
        let intervals = report.revisits
        let observed = intervals.filter { $0.windows > 0 }.count
        let target = report.targets[current]
        let matches = report.candidates.filter { $0.target.name == target.name }
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("线路分析",systemImage:"point.topleft.down.curvedto.point.bottomright.up").font(.headline)
                Spacer()
                Text("\(observed) / \(intervals.count) 点有机会").font(.subheadline.monospacedDigit())
            }
            Canvas { ctx,size in
                let highest = max(1,intervals.map(\.windows).max() ?? 1)
                for (i,item) in intervals.enumerated() {
                    let x = size.width*CGFloat(route.chainage[i]/route.kilometres)
                    let y = (size.height-6)*CGFloat(item.windows)/CGFloat(highest)
                    let h = max(3,y)
                    let color:Color = item.windows == 0 ? .pink : .teal
                    let bar = CGRect(x:x-2,y:size.height-h,width:4,height:h)
                    ctx.fill(Path(roundedRect:bar,cornerRadius:2),with:.color(color))
                    if i == current {
                        let halo = CGRect(x:x-5,y:size.height-h-4,width:10,height:10)
                        ctx.stroke(Path(ellipseIn:halo),with:.color(.primary),lineWidth:2)
                    }
                }
            }.frame(height:64).padding(.horizontal,6).accessibilityHidden(true)
            HStack {
                Text("0 km")
                Spacer()
                Text(String(format:"%.3f km",route.kilometres))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Slider(value:Binding(get:{ Double(current) },set:{ current = Int($0.rounded()) }),
                   in:0...Double(intervals.count-1),step:1)
                .accessibilityLabel("线路里程点").accessibilityValue(target.name)
                .accessibilityIdentifier("duty.imaging.routeCursor")
            Text(target.name).font(.headline.monospacedDigit())
            Text(target.point.orbitLabel + String(format:" · %.2f m",target.point.altitude*1000))
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            LabeledContent("合并后窗口",value:"\(intervals[current].windows) 次")
            LabeledContent("最长空档",value:imagingDuration(intervals[current].longestOutage))
            if matches.isEmpty { Text("此点无匹配机会").foregroundStyle(DS.Palette.warning) }
            else { ForEach(matches) { row in ImagingSceneLink(row:row,pick:pick) } }
            Text("柱高表示合并后的窗口数，红点表示无机会。按椭球里程分段、球面插值采样，不能推断连续带状覆盖。")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline).card()
    }
}
