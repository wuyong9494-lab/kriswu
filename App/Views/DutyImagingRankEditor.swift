import SwiftUI

/// Edit a draft so cancelling or dragging a weight never changes the underlying result list.
@MainActor
struct DutyImagingRankEditor: View {
    typealias Rank = DutyImagingRank
    let report: DutyImaging.Report
    let hasWeather: Bool
    let canLink: Bool
    let apply: (Rank, Bool) -> Void
    @State private var draft: Rank
    @State private var clearForecasts = false
    @Environment(\.dismiss) private var dismiss

    init(report: DutyImaging.Report, current: Rank, hasWeather: Bool, canLink: Bool,
         apply: @escaping (Rank, Bool) -> Void) {
        self.report = report
        self.hasWeather = hasWeather
        self.canLink = canLink
        self.apply = apply
        _draft = State(initialValue:current)
    }

    private var series: [Rank.Series] {
        let available = Set(report.trackNames.map { Rank.Series.label(for:$0) })
        return Rank.Series.allCases.filter { $0 == .any || available.contains($0) }
    }

    private var valid: Bool {
        draft.order != .weighted || draft.weights.values.contains(where: { $0 > 0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                scope
                weather
                ranking
                Button("恢复全部机会和默认排序") { draft = Rank() }
            }
            .appList()
            .navigationTitle("筛选与评分")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("应用") { apply(draft,clearForecasts); dismiss() }
                        .disabled(!valid).accessibilityIdentifier("duty.imaging.rank.apply")
                }
            }
        }.privacySensitive()
    }

    private var scope: some View {
        Section {
            if report.targets.count > 1 {
                Picker("目标点",selection:$draft.target) {
                    Text("全部点位").tag(String?.none)
                    ForEach(report.targets) { site in Text(site.name).tag(Optional(site.name)) }
                }
            }
            if series.count > 2 {
                Picker("名称系列",selection:$draft.series) {
                    ForEach(series,id:\.self) { Text($0.rawValue).tag($0) }
                }
            }
            Picker("几何侧摆",selection:$draft.side) {
                ForEach(Rank.Side.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            if report.hasPointing || report.usedElevationGrid {
                Toggle("排除已发现的光轴或地形冲突",isOn:$draft.excludeConflicts)
            }
            Toggle("追加太阳高度下限",isOn:Binding(
                get:{ draft.minLight != nil },
                set:{ draft.minLight = $0 ? max(report.limits.sun,0) : nil }))
            if draft.minLight != nil {
                ImagingAngleInput(title:"太阳高度",value:Binding(
                    get:{ draft.minLight ?? 0 },set:{ draft.minLight = $0 }),lower:-90)
            }
        } header: {
            Text("候选时刻")
        } footer: {
            Text("在已算出的窗口中筛选。系列按卫星名称归类，侧摆按目标所需方向判断。修改原始约束请返回「改条件」。")
        }
    }

    private var weather: some View {
        Section {
            if hasWeather && !clearForecasts {
                Toggle("限制点位预报云量",isOn:Binding(
                    get:{ draft.maxCloud != nil },set:{ draft.maxCloud = $0 ? 30 : nil }))
                if let value = draft.maxCloud {
                    Stepper("云量不高于 \(value)%",value:Binding(
                        get:{ draft.maxCloud ?? 30 },set:{ draft.maxCloud = $0 }),in:0...100,step:5)
                }
                Button("移除本次预报",role:.destructive) {
                    clearForecasts = true
                    draft.maxCloud = nil
                    draft.weights[.cloud] = 0
                    if draft.order == .cloud { draft.order = .time }
                }
            } else {
                Text(canLink ? "进入成像几何，打开点位云量并授权查询。将预报带回时间轴后可选「用于机会排序」。" : "当前未接入可用的点位预报。")
                if draft.maxCloud != nil {
                    Button("取消云量限制") { draft.maxCloud = nil }
                }
            }
        } header: { Text("云量") } footer: {
            Text("仅匹配同一地点、相差不超过 30 分钟的有效预报。限制云量时，缺测的机会不入选。退到后台自动清除预报。")
        }
    }

    private var ranking: some View {
        Section {
            Toggle("按自定评分排序",isOn:Binding(
                get:{ draft.order == .weighted },set:{ draft.order = $0 ? .weighted : .time }))
                .accessibilityIdentifier("duty.imaging.rank.weighted")
            if draft.order == .weighted {
                ForEach(Rank.Criterion.allCases,id:\.self) { item in
                    weight(item)
                }
                if !valid {
                    Text("请至少保留一项正权重。").foregroundStyle(DS.Palette.warning)
                }
                DisclosureGroup("评分如何计算") {
                    VStack(alignment:.leading,spacing:8) {
                        Text("开启越早，剩余分析时长占比越大。侧摆从 0° 到 90° 线性递减，太阳从 −90° 到 90° 线性递增。")
                        Text("分辨率按 1 ÷（1 + GSD 米数）计，云量按 1 − 预报占比计。各项按权重平均，满分 100。")
                        Text("分数只表达个人偏好。光轴、地形和冲突仍须独立核验。")
                    }.font(.footnote).foregroundStyle(.secondary).padding(.vertical,5)
                }
            }
        } header: { Text("权重") } footer: {
            if draft.order == .weighted {
                Text("零权重不参与。已发现光轴或地形冲突，或缺少任一已选指标时不给分，置于列表末尾。")
            }
        }
    }

    private func weight(_ item: Rank.Criterion) -> some View {
        let value = draft.weights[item] ?? 0
        let total = draft.weights.values.reduce(0,+)
        let share = total > 0 ? Double(value) * 100 / Double(total) : 0
        let missingCloud = item == .cloud && (!hasWeather || clearForecasts)
        let missingGSD = item == .resolution && !report.candidates.contains(where:{ $0.groundSampleM != nil })
        return VStack(alignment:.leading,spacing:4) {
            LabeledContent(item.rawValue,value:String(format:"%d  ·  %.0f%%",value,share)).monospacedDigit()
            if missingCloud || missingGSD {
                Text(missingCloud ? "缺少点位预报" : "需要载荷焦距和探元尺寸")
                    .font(.caption).foregroundStyle(.secondary)
                if value != 0 { Button("移除此权重") { draft.weights[item] = 0 } }
            } else {
                Slider(value:Binding(get:{ Double(draft.weights[item] ?? 0) },
                                     set:{ draft.weights[item] = Int($0.rounded()) }),
                       in:0...10,step:1)
                    .accessibilityLabel(item.rawValue + "权重")
            }
        }
    }
}
