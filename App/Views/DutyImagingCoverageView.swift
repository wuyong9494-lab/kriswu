import SwiftUI

/// Draw the same projected polygons used for the union statistics.
/// Highlight one spacecraft's scenes without changing the analysis result.
struct ImagingRegionSummary: View {
    let region: DutyImagingRegion
    let report: DutyImaging.Report
    @State private var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let coverage = report.combined {
                HStack {
                    Text("区域覆盖").font(.headline)
                    Spacer()
                    Text(String(format: "约 %.3f km²", coverage.areaKM2))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                ImagingCoveragePlot(coverage: coverage, selected: selected)
                if let selected {
                    Button("取消高亮 · " + selected) { self.selected = nil }.font(.callout).frame(minHeight: 44)
                }
                HStack {
                    metric("联合覆盖", coverage.coveragePercent, color: DS.Palette.info)
                    Spacer()
                    metric("重复覆盖", coverage.overlapPercent, color: DS.Palette.textPrimary)
                    Spacer()
                    metric("未覆盖", 100 - coverage.coveragePercent, color: DS.Palette.textSecondary)
                }
                Text("按 \(coverage.scenes) / \(report.candidates.count) 景估算。白圈为参考点，颜色越亮表示覆盖次数越多。")
                    .font(.caption).foregroundStyle(.secondary)
                if coverage.scenes < report.candidates.count {
                    Text("部分机会缺视场参数或边缘无法投影，未纳入覆盖。")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                DisclosureGroup("各星新增覆盖") {
                    ForEach(coverage.plan) { item in
                        Button {
                            selected = selected == item.id ? nil : item.id
                        } label: {
                            HStack {
                                Text(item.id)
                                Spacer()
                                Text(String(format: "+%.2f%%", item.percent)).monospacedDigit()
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                    if let date = coverage.completedAt {
                        LabeledContent("预计覆盖完成", value: imagingDate(date)).font(.subheadline)
                    }
                    Text("按每景结束时刻归入最先覆盖该处的卫星。仅估算全部候选景的联合潜力，未做排程。")
                        .font(.caption).foregroundStyle(.secondary)
                }.font(.subheadline.weight(.medium))
                Text(coverage.highDensity ? "高密度窗口 · 等面积投影分层积分估计。" :
                    "WGS84 等面积投影 · 离散视场边界求交。未考虑地形和实际姿态。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(String(format: "目标区域约 %.3f km²", region.ellipsoidAreaKM2)).font(.headline)
                ImagingTargetPlot(region: region)
                Text("按白圈参考点计算。请核对视场参数、窗口和星历覆盖。无法投影时不估算面积占比。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.card()
    }

    private func metric(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "%.2f%%", value)).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ImagingCoveragePlot: View {
    let coverage: DutyImagingCoverage
    let selected: String?
    var body: some View {
        let x = coverage.outline.map(\.x), y = coverage.outline.map(\.y)
        let lo = SIMD2(x.min() ?? 0, y.min() ?? 0), hi = SIMD2(x.max() ?? 0, y.max() ?? 0)
        let center = (lo+hi)*0.5
        ImagingPlot(outline: coverage.outline, center: center, extent: hi-lo, aim: .zero,
                    scenes: coverage.footprints, names: coverage.trackNames, selected: selected)
    }
}

struct ImagingTargetPlot: View {
    let region: DutyImagingRegion
    var body: some View {
        ImagingPlot(outline: region.outline, center: region.extent * 0.5, extent: region.extent,
                    aim: region.anchor, scenes: [], names: [], selected: nil)
    }
}

private struct ImagingPlot: View {
    typealias XY = SIMD2<Double>
    let outline: [XY]
    let center, extent, aim: XY
    let scenes: [[XY]]
    let names: [String]
    let selected: String?

    var body: some View {
        Canvas { ctx, size in
            let ratio = min(Double(size.width-24)/extent.x, Double(size.height-24)/extent.y)
            func project(_ p: XY) -> CGPoint {
                let offset = (p-center)*ratio
                return CGPoint(x: size.width/2 + CGFloat(offset.x), y: size.height/2 - CGFloat(offset.y))
            }
            func polygon(_ xy: [XY]) -> Path {
                var path = Path()
                path.addLines(xy.map(project))
                path.closeSubpath()
                return path
            }
            let border = polygon(outline)
            ctx.fill(border, with: .color(.white.opacity(0.09)))
            ctx.drawLayer { layer in
                layer.clip(to: border)
                for (i,vertices) in scenes.enumerated() {
                    let active = selected == names[i]
                    let color: Color = active ? .orange : .cyan
                    let opacity = (selected == nil || active) ? 0.4 : 0.06
                    let path = polygon(vertices)
                    layer.fill(path, with: .color(color.opacity(opacity)), style: FillStyle(eoFill: true))
                }
            }
            ctx.stroke(border, with: .color(.cyan), lineWidth: 1.2)
            let point = project(aim)
            let dot = CGRect(x: point.x-5, y: point.y-5, width: 10, height: 10)
            ctx.fill(Path(ellipseIn: dot), with: .color(.black.opacity(0.5)))
            ctx.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 2)
        }
        .frame(height: 170)
        .background(Color(red: 0.05, green: 0.12, blue: 0.22), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }
}
