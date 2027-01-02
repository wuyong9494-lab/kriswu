import SwiftUI

@MainActor
struct DutyImagingResults: View {
    typealias Candidate = DutyImaging.Candidate
    let report: DutyImaging.Report
    let tracks: [DutyGlobe.Track]
    let source: String
    let replay: (String, DutyGlobe.Station, Date, DutyOrbitReplay) -> Void
    @State private var order = DutyImaging.Order.time
    @State private var detail: Candidate?
    @State private var comparing = false
    @State private var comparePick: Candidate?
    @State private var keyword = ""
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width

    private var filtered: [Candidate] {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = report.candidates.filter {
            query.isEmpty || $0.track.localizedStandardContains(query) || $0.target.name.localizedStandardContains(query)
        }
        return order.ordered(list)
    }

    var body: some View {
        let rows = filtered
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                header
                HStack(spacing: 12) {
                    DutyReportExport(report: report, source: source)
                    Spacer(minLength: 4)
                    DutyImagingAuditButton(report: report, source: source, tracks:tracks)
                }.font(.callout.weight(.medium)).frame(minHeight: 44)
                if let region = report.region {
                    ImagingRegionSummary(region:region,report:report) { detail = $0 }
                }
                if let route = report.route {
                    ImagingRouteSummary(route:route,report:report) { detail = $0 }
                }
                if report.candidates.isEmpty {
                    empty
                } else {
                    let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading))
                                                  : AnyLayout(HStackLayout())
                    layout {
                        Text("\(rows.count) 次机会").font(.headline).frame(maxWidth:.infinity,alignment:.leading)
                        if rows.count > 1 {
                            Button { comparing = true } label: {
                                Label("对比 A/B",systemImage:"rectangle.split.2x1")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal,10).padding(.vertical,7)
                                    .background(Color.accentColor.opacity(0.12),in:Capsule())
                                    .frame(minHeight:44).contentShape(Rectangle())
                            }.accessibilityIdentifier("duty.imaging.compare")
                        }
                        Picker("排序", selection: $order) {
                            ForEach(DutyImaging.Order.allCases, id: \.self) { item in
                                if item != .area || report.combined != nil { Text(item.rawValue).tag(item) }
                            }
                        }.pickerStyle(.menu).accessibilityIdentifier("duty.imaging.sort")
                    }
                    if order == .balance {
                        Text("按太阳高度角减离轴角，从大到小排列。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if rows.isEmpty { Text("没有匹配的卫星或目标点。").foregroundStyle(.secondary) }
                    ForEach(rows) { row in result(row) }
                }
                if !report.missing.isEmpty || !report.partial.isEmpty {
                    DisclosureGroup("核对星历覆盖") {
                        issue("无覆盖", report.missing)
                        issue("仅部分覆盖", report.partial)
                    }.font(.footnote).card()
                }
                Text("本机时间 · \(TimeZone.current.identifier) · 窗口依据所选几何条件。候选时刻取可行范围内最小离轴点，未校验实际任务冲突。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: DS.readableWidth)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .sheet(isPresented:$comparing,onDismiss:{
            if let selected = comparePick {
                comparePick = nil
                detail = selected
            }
        }) {
            if rows.count > 1 {
                ImagingComparison(rows:rows,tracks:tracks,report:report,source:source) { comparePick = $0 }
                    .orbitPageSize(width == .regular)
            }
        }
        .navigationDestination(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) {
            if let item = detail, let track = tracks.first(where: { $0.id == item.track }) {
                DutyImagingDetail(row: item, track: track, source: source, report: report, replay: replay)
            }
        }
    }

    @ViewBuilder private func issue(_ title: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            Text("\(title) · " + names.joined(separator: "、"))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(source, systemImage: "scope").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(report.passes) 次可见过境").font(.subheadline)
            }.foregroundStyle(DS.Palette.textSecondary)
            if !report.candidates.isEmpty {
                ImagingIntervalChart(report: report)
                DisclosureGroup("联合重访") {
                    ForEach(report.revisits) { item in
                        revisit(item)
                    }
                    Text("同点重叠窗口合并。最长空档含查询起止两端，缺失星历也计作空档。")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(.subheadline.weight(.medium)).padding(.vertical, 5)
            }
            DisclosureGroup("过境筛选明细") {
                VStack(spacing: 6) {
                    LabeledContent("侧摆超限", value: String(report.rejectedByRoll))
                    LabeledContent("俯仰超限", value: String(report.rejectedByPitch))
                    LabeledContent("光照不足", value: String(report.rejectedBySun))
                    LabeledContent("跟踪速率或 GSD 不满足", value: String(report.rejectedBySensor))
                    LabeledContent("扣除稳定时间后过短", value: String(report.rejectedByTime))
                    Text("按以上顺序统计排除原因，同一过境可产生多个独立窗口。")
                        .font(.caption).foregroundStyle(.secondary)
                }.monospacedDigit().padding(.vertical, 6)
            }.font(.subheadline.weight(.medium)).padding(.vertical, 4)
            if report.indeterminate > 0 {
                Text("\(report.indeterminate) 次过境缺少有效运动方向，无法判定侧摆。")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if !report.missing.isEmpty || !report.partial.isEmpty {
                Text("\(report.missing.count) 颗无星历，\(report.partial.count) 颗仅部分覆盖。")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
            if report.candidates.count > 4 {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索卫星或目标", text: $keyword)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if !keyword.isEmpty {
                        Button { keyword = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("清除关键词")
                    }
                }.frame(minHeight: 44)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func revisit(_ item: DutyImaging.Revisit) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            Text(item.target.name).font(.headline)
            Text("\(item.trackCount) 颗卫星 · \(item.windows) 段 · 累计 \(imagingDuration(item.available))")
            LabeledContent("平均重访间隔", value: item.meanSpacing.map(imagingDuration) ?? (item.windows == 0 ? "无窗口" : "仅一个窗口"))
            LabeledContent("最长空档", value: imagingDuration(item.longestOutage))
        }.monospacedDigit().padding(.vertical, 6)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "scope").font(.largeTitle).foregroundStyle(.secondary)
            Text("本次没有符合条件的机会").font(.headline)
            Text(report.passes == 0 ? "请核对目标和星历覆盖，或调整查询时间。" : "请检查上方原因，点「改条件」调整筛选。")
                .font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.vertical, 36)
    }

    private func result(_ row: Candidate) -> some View {
        let layout = type >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return Button { detail = row } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("🛰️  " + row.track).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.textPrimary)
                    Spacer(minLength: 5)
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                }
                layout {
                    Text(imagingDate(row.instant)).font(.headline).foregroundStyle(DS.Palette.textPrimary)
                    if type < .xLarge { Spacer(minLength: 2) }
                    Text(row.best.rollText).font(.headline.bold()).foregroundStyle(DS.Palette.info)
                }.monospacedDigit()
                Text(row.target.name + "  ·  " + row.best.direction + "  ·  " + imagingDuration(row.duration))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Divider()
                Text(imagingDate(row.window.start) + " – " + imagingDate(row.window.end))
                    .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(DS.Palette.textPrimary)
                Text(String(format: "太阳 %.1f°   ·   离轴 %.1f°   ·   斜距 %.1f km",
                            row.best.sunElevation, row.best.offNadir, row.best.range))
                    .font(.footnote.monospacedDigit()).foregroundStyle(DS.Palette.textSecondary)
                if let proportion = row.swath?.coveragePercent {
                    Text(String(format: "本景估算覆盖约 %.2f%%", proportion)).font(.footnote).foregroundStyle(DS.Palette.info)
                }
                if let gsd = row.groundSampleM {
                    Text(String(format: "最差方向 GSD 约 %.3f m", gsd)).font(.footnote).foregroundStyle(.secondary)
                }
                if row.window.clippedStart || row.window.clippedEnd {
                    Text("起止受星历或查询时段限制").font(.caption).foregroundStyle(DS.Palette.warning)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
        .multilineTextAlignment(.leading)
        .buttonStyle(.plain)
        .accessibilityIdentifier("duty.imaging.result")
    }
}

func imagingDuration(_ seconds: Double) -> String {
    if seconds < 60 { return String(format: "%.3f 秒", seconds) }
    let total = Int(seconds.rounded())
    if total < 3600 { return "\(total / 60) 分 \(total % 60) 秒" }
    return "\(total / 3600) 小时 \(total / 60 % 60) 分"
}

private struct ImagingIntervalChart: View {
    let report: DutyImaging.Report

    var body: some View {
        let start = report.interval.lowerBound, end = report.interval.upperBound
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("成像窗口").font(.headline)
                Spacer()
                Text("左摆").foregroundStyle(DS.Palette.info)
                Text("右摆").foregroundStyle(.orange)
            }.font(.caption.weight(.medium))
            Canvas { context, size in
                let half = size.height / 2
                let scale = size.width / CGFloat(end.timeIntervalSince(start))
                for i in 0...8 {
                    let x = CGFloat(i) * size.width / 8
                    let line = CGRect(x: x, y: 0, width: 1, height: size.height)
                    context.fill(Path(line), with: .color(.secondary.opacity(0.15)))
                }
                for row in report.candidates {
                    let x = CGFloat(row.window.start.timeIntervalSince(start)) * scale
                    let width = max(2, CGFloat(row.duration) * scale)
                    let left = row.best.roll < -0.0005
                    let neutral = abs(row.best.roll) < 0.0005
                    let y = neutral ? half/2 : (left ? CGFloat(0) : half)
                    let rect = CGRect(x: min(x, size.width-width), y: y+1, width: width, height: half-2)
                    let color: Color = neutral ? .secondary : (left ? DS.Palette.info : .orange)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
                }
            }.frame(height: 38).accessibilityHidden(true)
            HStack {
                Text(imagingDate(start))
                Spacer()
                Text(imagingDate(end))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(.vertical, 5)
    }
}
