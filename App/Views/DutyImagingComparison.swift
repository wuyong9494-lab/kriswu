import SwiftUI

/// The board is scoped to the filtered report that opened it. Edits here
/// never change the underlying propagation or the user's analysis settings.
@MainActor
struct ImagingComparison: View {
    typealias Candidate = DutyImaging.Candidate
    typealias Board = DutyOpportunity
    let rows: [Candidate]
    let tracks: [DutyGlobe.Track]
    let report: DutyImaging.Report
    let source: String
    let pick: (Candidate) -> Void
    private let targets: [String]
    private let hasConflict: Bool
    private let hasCoverage: Bool
    private let epochs: [String:Date]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var fontSize
    @State private var query: Board.Query
    @State private var snapshot: Board?
    @State private var expanded = false
    @State private var showB = true
    @State private var utc = false
    @State private var error: String?

    init(rows:[Candidate],tracks:[DutyGlobe.Track],report:DutyImaging.Report,source:String,
         pick:@escaping (Candidate) -> Void) {
        self.rows = rows
        self.tracks = tracks
        self.report = report
        self.source = source
        self.pick = pick
        let available = Set(rows.map { $0.target.name })
        self.targets = report.targetNames.filter { available.contains($0) }
        self.hasConflict = rows.contains(where:Board.conflicted)
        self.hasCoverage = report.region != nil && rows.lazy.filter { $0.swath?.coveragePercent != nil }.prefix(2).count == 2
        self.epochs = Board.elementEpochs(tracks)
        _query = State(initialValue:Board.initial(rows))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let wide = geo.size.width >= 740 && fontSize < .xxLarge
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        filters
                        if let snapshot, snapshot.query == query {
                            review(snapshot,wide:wide)
                        } else if let error {
                            Text(error).foregroundStyle(DS.Palette.warning)
                        } else {
                            ProgressView(query.goal == .contribution ? "正在核算两景新增覆盖" : "比较窗口")
                                .frame(maxWidth:.infinity).padding(.vertical,40)
                        }
                    }
                    .frame(maxWidth:wide ? 1130 : DS.readableWidth).padding()
                    .frame(maxWidth:.infinity)
                }
            }
            .background(AppBackground())
            .navigationTitle("机会对比").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(utc ? "UTC" : "本地时间") { utc.toggle() }
                        .accessibilityLabel(utc ? "切换到本地时间" : "切换到 UTC")
                        .accessibilityIdentifier("duty.imaging.compare.clock")
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("duty.imaging.compare.done")
                }
            }
        }
        .privacySensitive()
        .task(id:query) { await update() }
    }

    private func update() async {
        error = nil
        let request = query, candidates = rows, region = report.region, epochs = self.epochs
        let task = Task.detached(priority:.userInitiated) {
            try Board.evaluate(candidates,region:region,query:request,epochs:epochs)
        }
        do {
            let result = try await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
            guard !Task.isCancelled, request == query else { return }
            snapshot = result
        } catch {
            if !Task.isCancelled, request == query { self.error = error.localizedDescription }
        }
    }

    private var filters: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:12) {
                if targets.count > 1 {
                    Menu {
                        Button("跨目标手选") { selectTarget(nil) }
                        ForEach(targets,id:\.self) { name in
                            Button(name) { selectTarget(name) }
                        }
                    } label: {
                        Label(query.target ?? "跨目标手选",systemImage:"chevron.down.circle")
                            .font(.subheadline.weight(.semibold)).frame(minHeight:44)
                    }.accessibilityIdentifier("duty.imaging.compare.target")
                } else {
                    Label(query.target ?? "目标",systemImage:"scope").font(.subheadline.bold())
                }
                Spacer(minLength:0)
                Button { expanded.toggle() } label: {
                    Label(query.minimumSun > -90 ? "≥ \(Int(query.minimumSun))°" : "筛选",
                          systemImage:expanded ? "chevron.up.circle" : "slider.horizontal.3")
                        .font(.subheadline.weight(.medium)).frame(minHeight:44)
                }.accessibilityIdentifier("duty.imaging.compare.sun")
            }
            if expanded {
                HStack {
                    Text("中心时刻太阳高度").font(.subheadline)
                    Spacer()
                    Button("恢复") { reset() }.frame(minHeight:44)
                }
                Slider(value:Binding(get:{ query.minimumSun },set:{ value in
                    query.minimumSun = value
                    query.resetPicks()
                }),in:-90...90,step:1)
                .accessibilityLabel("中心时刻太阳高度下限")
                .accessibilityValue(query.minimumSun == -90 ? "不追加限制" : "\(Int(query.minimumSun)) 度")
                .accessibilityIdentifier("duty.imaging.compare.minSun")
                if hasConflict {
                    Toggle("隐藏已知遮挡或光轴视场外的机会",isOn:Binding(
                        get:{ query.hideConflicts },set:{ query.hideConflicts = $0; query.resetPicks() }))
                        .font(.subheadline)
                }
                if !epochs.isEmpty {
                    Toggle("仅保留距根数历元不超过 48 小时的机会",isOn:Binding(
                        get:{ query.requireFreshElements },set:{ query.requireFreshElements = $0; query.resetPicks() }))
                        .font(.subheadline).accessibilityIdentifier("duty.imaging.compare.fresh")
                }
                Text("只在当前结果中筛选最小离轴时刻，窗口边界保持原值。需对全程限制光照时，请返回「改条件」。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let snapshot, snapshot.query == query {
                Text("\(snapshot.matches.count) / \(snapshot.total) 段 · \(source)")
                    .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
            }
            if query.requireFreshElements || query.hideConflicts {
                Text([query.requireFreshElements ? "根数历元 ±48 小时" : nil,
                      query.hideConflicts ? "隐藏已知冲突" : nil].compactMap { $0 }.joined(separator:" · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.card(padding:12)
    }

    private func reset() {
        let target = query.target
        query = Board.Query(target:target)
        showB = true
    }

    private func selectTarget(_ name:String?) {
        query.target = name
        query.resetPicks()
        showB = name != nil
    }

    @ViewBuilder private func review(_ board:Board,wide:Bool) -> some View {
        if let i = board.a {
            let current = showB ? board.b ?? i : i
            let row = rows[current]
            let layout = wide ? AnyLayout(HStackLayout(alignment:.top,spacing:16))
                              : AnyLayout(VStackLayout(alignment:.leading,spacing:14))
            layout {
                VStack(alignment:.leading,spacing:12) {
                    DutyOpportunityPreview(row:row,track:tracks.first { $0.id == row.track },
                                           role:current == i ? "A" : "B",time:date(row.instant))
                        .id(row.id)
                    if board.b != nil {
                        Picker("地图上的机会",selection:$showB) {
                            Text("A  ·  " + rows[i].best.rollText).tag(false)
                            if let j = board.b { Text("B  ·  " + rows[j].best.rollText).tag(true) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("duty.imaging.compare.focus")
                    }
                    Button { pick(row); dismiss() } label: {
                        Label(current == i ? "查看 A 的详情与回放" : "查看 B 的详情与回放",
                              systemImage:"globe.asia.australia.fill")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity,minHeight:44)
                            .contentShape(Rectangle())
                    }.buttonStyle(.bordered).accessibilityIdentifier("duty.imaging.compare.detail")
                    if query.target != nil { strategy(board) }
                    if let delta = board.delta { summary(delta,board:board) }
                    if wide { evidence(row) }
                }.frame(maxWidth:.infinity)
                VStack(alignment:.leading,spacing:14) {
                    choices(board,i)
                    if let j = board.b {
                        metrics(rows[i],rows[j],board)
                    } else if board.matches.count > 1 {
                        Text("无法核算新增覆盖，请选择有视场投影的 A 或更换 B 的偏好。")
                            .foregroundStyle(DS.Palette.warning).font(.subheadline).card()
                    } else {
                        Text("仅剩一段机会，调整筛选或换一个目标可继续对比。")
                            .foregroundStyle(.secondary).font(.subheadline).card()
                    }
                    if !wide { evidence(row) }
                }.frame(maxWidth:.infinity)
            }
        } else {
            VStack(spacing:10) {
                Image(systemName:"sun.horizon").font(.title)
                Text("筛选后无机会").font(.headline)
                Button("恢复当前目标的全部窗口") { reset() }.frame(minHeight:44)
            }.frame(maxWidth:.infinity).card()
        }
    }

    private func strategy(_ board:Board) -> some View {
        Menu {
            ForEach(Board.Goal.allCases,id:\.rawValue) { goal in
                if goal != .contribution || hasCoverage {
                    Button {
                        query.goal = goal
                        query.manualB = nil
                        showB = true
                    } label: {
                        if goal == query.goal && !board.manualB { Label(goal.rawValue,systemImage:"checkmark") }
                        else { Text(goal.rawValue) }
                    }
                }
            }
        } label: {
            HStack {
                Label(board.manualA ? "A 已固定" : "A 最早中心",systemImage:"pin")
                    .foregroundStyle(.secondary)
                Spacer(minLength:5)
                Text("B " + (board.manualB ? "手选" : query.goal.rawValue))
                Image(systemName:"chevron.up.chevron.down")
            }
            .font(.subheadline.weight(.medium)).frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityIdentifier("duty.imaging.compare.strategy")
    }

    private func summary(_ delta:Board.Delta,board:Board) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("B 相对 A · 各自最小离轴时刻").font(.caption.weight(.medium))
            Text(delta.seconds == 0 ? "同时" : (delta.seconds > 0 ? "晚 " : "早 ") + imagingDuration(abs(delta.seconds)))
                .font(.system(.title,design:.rounded,weight:.bold))
            if !delta.sameTarget {
                Text("当前选择跨目标，时间差不能用于判断重访。").font(.subheadline)
            }
            let side = delta.reverses ? " · 左右方向相反" : ""
            Text(String(format:"侧摆幅度 %+.3f°",delta.rollMagnitude) + side).font(.headline)
            Text(String(format:"离轴 %+.3f°　太阳高度 %+.3f°",delta.offNadir,delta.sun))
            Text(String(format:"时长 %+.2f 秒　斜距 %+.2f km",delta.duration,delta.distance))
            if let a = board.ageHoursA, let b = board.ageHoursB {
                Text(String(format:"距根数历元 %+.2f 小时",b-a))
            }
            if let areas = board.areas {
                Divider().overlay(.white.opacity(0.35))
                Text(String(format:"B 新增约 %.2f 个百分点 · %.2f km²",areas.addedPercent,areas.addedKM2))
                Text(String(format:"两景合计 %.2f%% · 重叠 %.2f%%",areas.unionPercent,areas.overlapPercent))
                if areas.estimated { Text("密集边缘按分层采样近似。").font(.footnote) }
            }
            if board.anchorIsBest {
                Text("A 已满足所选偏好的最优值。B 显示其余窗口中该指标最优的一段。").font(.footnote)
            }
            if query.goal == .contribution && !board.manualB && query.target != nil {
                Text("仅比较有两景投影的 \(board.comparablePairs) / \(board.matches.count-1) 组。").font(.footnote)
            }
        }
        .font(.subheadline.monospacedDigit()).foregroundStyle(.white).frame(maxWidth:.infinity,alignment:.leading).padding()
        .background(LinearGradient(colors:[Color(red:0.04,green:0.13,blue:0.24),Color(red:0.08,green:0.29,blue:0.43)],
                                   startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
        .accessibilityElement(children:.combine).accessibilityIdentifier("duty.imaging.compare.summary")
    }

    private func choices(_ board:Board,_ first:Int) -> some View {
        VStack(spacing:10) {
            if board.matches.count > 1 {
                choose(first,other:board.b,board:board,roleA:true)
                if let b = board.b {
                    Divider()
                    choose(b,other:first,board:board,roleA:false)
                }
                HStack(spacing:16) {
                    if let b = board.b {
                        Button {
                            query.manualA = b
                            query.manualB = first
                            showB.toggle()
                        } label: {
                            Label("交换 A/B",systemImage:"arrow.up.arrow.down").frame(minHeight:44)
                        }.accessibilityIdentifier("duty.imaging.compare.swap")
                    }
                    if board.manualA || board.manualB {
                        Button("清除手选") { query.resetPicks(); showB = true }.frame(minHeight:44)
                    }
                }
            } else {
                Text(rows[first].track).font(.headline)
                Text(date(rows[first].instant)).font(.footnote.monospacedDigit())
            }
        }.card()
    }

    private func choose(_ index:Int,other:Int?,board:Board,roleA:Bool) -> some View {
        let item = rows[index]
        return NavigationLink {
            ImagingChoiceList(rows:rows,matches:board.matches,index:index,other:other,utc:utc) { i in
                if roleA { query.manualA = i } else { query.manualB = i }
                showB = !roleA
            }
        } label: {
            HStack {
                Text(roleA ? "A" : "B").font(.headline)
                    .frame(width:34,height:34).background(Color.accentColor.opacity(0.12),in:Circle())
                VStack(alignment:.leading,spacing:3) {
                    Text(item.track).font(.headline)
                    Text(item.target.name).font(.subheadline).foregroundStyle(.secondary)
                    Text(date(item.instant)).font(.footnote.monospacedDigit())
                    if Board.conflicted(item) {
                        Text("有地形遮挡或超出光轴视场").font(.caption).foregroundStyle(DS.Palette.warning)
                    }
                }
                Spacer()
                Image(systemName:"chevron.right")
            }.frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityIdentifier(roleA ? "duty.imaging.compare.a" : "duty.imaging.compare.b")
    }

    private func metrics(_ a:Candidate,_ b:Candidate,_ board:Board) -> some View {
        Group {
            VStack(spacing:12) {
                values("几何条件","A","B").font(.headline)
                Divider()
                values("侧摆",a.best.rollText,b.best.rollText)
                values("俯仰",a.best.pitchText,b.best.pitchText)
                values("离轴角",angle(a.best.offNadir),angle(b.best.offNadir))
                values("目标入射角",angle(a.best.incidence),angle(b.best.incidence))
                values("太阳高度",angle(a.best.sunElevation),angle(b.best.sunElevation))
                values("斜距",number(a.best.range,"km"),number(b.best.range,"km"))
                values("时长",imagingDuration(a.duration),imagingDuration(b.duration))
                values("星下点速度",number(a.groundSpeed,"km/s"),number(b.groundSpeed,"km/s"))
                if board.ageHoursA != nil || board.ageHoursB != nil {
                    values("距根数历元",number(board.ageHoursA,"h"),number(board.ageHoursB,"h"))
                    if (board.ageHoursA ?? 0) > 48 || (board.ageHoursB ?? 0) > 48 {
                        Text("有机会距根数历元超过 48 小时，请核对更新的根数。")
                            .font(.footnote).foregroundStyle(DS.Palette.warning)
                    }
                }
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

    private func evidence(_ row:Candidate) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("当前机会 · 待核验条件").font(.headline)
            if row.window.clippedStart || row.window.clippedEnd {
                Text("时段边界截断，窗口可能更长。").foregroundStyle(DS.Palette.warning)
            }
            if report.partial.contains(row.track) || !report.missing.isEmpty {
                Text("本次星历存在覆盖缺口。").foregroundStyle(DS.Palette.warning)
            }
            if let check = row.pointing, let inside = check.inside {
                Text(inside ? "光轴采样时刻在设定视场内" : "光轴采样时刻超出设定视场")
            } else {
                Text("光轴与视场尚未核验。")
            }
            Text("对星视线 · " + (row.terrain?.visibility.rawValue ?? "未核验"))
            Text("仅比较几何条件。实际云量、机动和任务冲突未纳入排序。")
                .font(.footnote).foregroundStyle(.secondary)
        }.font(.subheadline).frame(maxWidth:.infinity,alignment:.leading).card()
    }

    private func date(_ value:Date) -> String { utc ? DutySTK.stamp(value) : imagingDate(value) }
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
}

private struct ImagingChoiceList: View {
    let rows: [DutyImaging.Candidate]
    let matches: [Int]
    let index: Int
    let other: Int?
    let utc: Bool
    let choose: (Int) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let filtered = matches.filter { i in
            i != other && (search.isEmpty || rows[i].track.localizedStandardContains(search) ||
                            rows[i].target.name.localizedStandardContains(search))
        }
        List {
            if filtered.isEmpty { Text("没有匹配的机会。").foregroundStyle(.secondary) }
            ForEach(filtered,id:\.self) { i in
                Button {
                    dismiss()
                    choose(i)
                } label: {
                    VStack(alignment:.leading,spacing:5) {
                        HStack { Text(rows[i].track).font(.headline); if index == i { Image(systemName:"checkmark") } }
                        Text(rows[i].target.name).font(.subheadline).foregroundStyle(.secondary)
                        Text((utc ? DutySTK.stamp(rows[i].instant) : imagingDate(rows[i].instant)) + " · " + rows[i].best.rollText)
                            .font(.footnote.monospacedDigit())
                        Text(String(format:"离轴 %.2f°　太阳高度 %.2f°",rows[i].best.offNadir,rows[i].best.sunElevation))
                            .font(.footnote).foregroundStyle(.secondary)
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
