import SwiftUI

@MainActor
struct DutyImagingResults: View {
    typealias Candidate = DutyImaging.Candidate
    let report: DutyImaging.Report
    let tracks: [DutyGlobe.Track]
    let source: String
    let replay: (String, DutyGlobe.Station, Date) -> Void
    @State private var order = DutyImaging.Order.time
    @State private var detail: Candidate?
    @State private var keyword = ""
    @Environment(\.dynamicTypeSize) private var type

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
                if let region = report.region {
                    ImagingRegionSummary(region: region, report: report)
                }
                if report.candidates.isEmpty {
                    empty
                } else {
                    HStack {
                        Text("\(rows.count) 次机会").font(.headline)
                        Spacer()
                        Picker("排序", selection: $order) {
                            ForEach(DutyImaging.Order.allCases, id: \.self) { item in
                                if item != .area || report.cone != nil { Text(item.rawValue).tag(item) }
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
                Text("本机时间 · \(TimeZone.current.identifier) · 每次过境仅列最小离轴时刻。星历边界截断的机会可能不完整。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: DS.readableWidth)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .navigationDestination(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) {
            if let item = detail, let track = tracks.first(where: { $0.id == item.track }) {
                DutyImagingDetail(row: item, track: track, source: source, candidates: report.candidates, replay: replay)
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
            Label(source + " · 几何估算", systemImage: "scope").font(.headline).foregroundStyle(DS.Palette.info)
            Text("可见过境 \(report.passes) 次 · 侧摆超限 \(report.rejectedByRoll) · 光照不足 \(report.rejectedBySun)")
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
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
                Text(row.target.name).font(.callout).foregroundStyle(.secondary)
                Divider()
                Text(String(format: "太阳 %.1f°   ·   离轴 %.1f°   ·   斜距 %.1f km",
                            row.best.sunElevation, row.best.offNadir, row.best.range))
                    .font(.footnote.monospacedDigit()).foregroundStyle(DS.Palette.textSecondary)
                if let mask = row.footprint, let region = report.region {
                    Text("单帧范围内 \(mask.nonzeroBitCount) / \(region.samples.count) 个采样点")
                        .font(.footnote).foregroundStyle(DS.Palette.info)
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

private struct ImagingRegionSummary: View {
    let region: DutyImagingRegion
    let report: DutyImaging.Report
    var body: some View {
        let coverage = report.coverage
        return VStack(alignment: .leading, spacing: 10) {
            Text(String(format: "区域约 %.3f km²", region.area)).font(.headline)
            Canvas { ctx, size in
                let ratio = min(Double(size.width-16)/region.extent.x, Double(size.height-16)/region.extent.y)
                func project(_ p: DutyImagingRegion.XY) -> CGPoint {
                    let offset = (p-region.extent*0.5) * ratio
                    return CGPoint(x: size.width/2 + CGFloat(offset.x), y: size.height/2 - CGFloat(offset.y))
                }
                var shape = Path()
                shape.addLines(region.outline.map(project))
                shape.closeSubpath()
                ctx.fill(shape, with: .color(.cyan.opacity(0.10)))
                ctx.stroke(shape, with: .color(.cyan), lineWidth: 1.6)
                for (i, cell) in region.cells.enumerated() {
                    let bit: UInt64 = 1 << i
                    let color: Color = coverage.overlap & bit != 0 ? .orange : (coverage.union & bit != 0 ? .cyan : .gray)
                    let xy = project(cell)
                    let dot = CGRect(x: xy.x-3, y: xy.y-3, width: 6, height: 6)
                    ctx.fill(Path(ellipseIn: dot), with: .color(color))
                }
                let point = project(region.anchor)
                let aim = CGRect(x: point.x-6, y: point.y-6, width: 12, height: 12)
                ctx.stroke(Path(ellipseIn: aim), with: .color(.white), lineWidth: 2)
            }
            .frame(height: 170).background(Color(red: 0.05, green: 0.12, blue: 0.22), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
            if let cone = report.cone {
                let total = region.samples.count
                let count = coverage.union.nonzeroBitCount, repeated = coverage.overlap.nonzeroBitCount
                Text(String(format: "累计约 %.0f%% · 重复约 %.0f%%", Double(count)*100/Double(total), Double(repeated)*100/Double(total)))
                    .font(.headline.monospacedDigit())
                Text("单次 \(count-repeated) · 多次 \(repeated) · 未覆盖 \(total-count)")
                    .font(.subheadline.monospacedDigit())
                Text(String(format: "全部候选时刻，圆形半视场 %.2f°。青色单次、橙色重复、灰色未覆盖，白圈为参考点。按网格采样估算，未模拟实际幅宽。", cone))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("按白圈参考点计算。未提供视场半角，不估算覆盖率。").font(.footnote).foregroundStyle(.secondary)
            }
        }.card()
    }
}
