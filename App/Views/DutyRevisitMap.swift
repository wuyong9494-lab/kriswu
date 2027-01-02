import SwiftUI

/// Local equal-area plane. A coloured tile represents the interior sample at
/// its centre. Gaps in the sampling grid are deliberately left unpainted.
@MainActor
struct DutyRevisitMap: View {
    typealias Grid = DutyRevisit.Grid
    typealias Cell = DutyRevisit.Cell
    typealias XY = SIMD2<Double>
    let region: DutyImagingRegion
    let geometric: Grid
    let projected: Grid?
    let total: Int
    @State private var useProjection = true
    @State private var showWait = false
    @State private var marker: Int?

    var body: some View {
        let grid = (useProjection ? projected : nil) ?? geometric
        let selected = grid.cells.first(where: { $0.id == marker }) ?? grid.cells.first
        return VStack(alignment:.leading,spacing:10) {
            Text("区域重访热力图").font(.headline)
            if projected != nil {
                Picker("口径",selection:$useProjection) {
                    Text("地平线可见").tag(false)
                    Text("载荷投影").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("duty.revisit.layer")
            }
            if grid.projected {
                Text("可估算 \(grid.valid) / \(total) 景。按景中心时刻统计，未校验逐行曝光或实际姿态。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("仰角 ≥ 0° 的几何可见段，未应用载荷或侧摆约束。")
                    .font(.caption).foregroundStyle(.secondary)
                if projected == nil {
                    Text("无可用投影。请检查候选、载荷视场和星历范围。")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
            }
            Picker("热力图指标",selection:$showWait) {
                Text("合并次数").tag(false)
                Text("最长等待").tag(true)
            }.pickerStyle(.segmented)
            let maximum = showWait ? (grid.cells.map(\.timeline.maxWait).max() ?? 0) : Double(grid.peak)
            map(grid,maximum:maximum,current:selected?.id)
            HStack(spacing:8) {
                Text("0")
                Capsule().fill(LinearGradient(colors:[color(0),color(0.25),color(0.5),color(0.75),color(1)],
                                               startPoint:.leading,endPoint:.trailing)).frame(height:7)
                Text(showWait ? imagingDuration(maximum) : "\(grid.peak) 次")
            }.font(.caption.monospacedDigit())
            Text("\(grid.covered) / \(grid.cells.count) 个采样点有覆盖。白框为所选点，点选可切换。未着色处未采样，不能推断面积。")
                .font(.caption).foregroundStyle(.secondary)
            if let selected {
                detail(grid,selected:selected)
            }
            DisclosureGroup("独有采样点") {
                ForEach(grid.counts.keys.sorted(),id:\.self) { name in
                    LabeledContent(name,value:"独有 \(grid.unique[name,default:0]) / \(grid.counts[name,default:0])")
                        .frame(minHeight:36)
                }
                Text("只有该星覆盖的采样点数 / 该星覆盖点数。").foregroundStyle(.secondary)
            }.font(.footnote)
        }.card()
    }

    private func detail(_ grid: Grid, selected: Cell) -> some View {
        let value = selected.timeline
        return VStack(alignment:.leading,spacing:5) {
            Picker("采样点",selection:Binding(get:{ selected.id },set:{ marker = $0 })) {
                ForEach(grid.cells) { cell in Text(cell.location.orbitLabel).tag(cell.id) }
            }.pickerStyle(.menu).accessibilityIdentifier("duty.revisit.cell")
            LabeledContent("覆盖卫星",value:"\(selected.tracks.count) 颗 · \(value.visits.count) 次")
            LabeledContent("平均重访",value:value.meanPeriod.map(imagingDuration) ?? "—")
            LabeledContent("最短重访",value:value.minPeriod.map(imagingDuration) ?? "—")
            LabeledContent("最长等待",value:imagingDuration(value.maxWait))
            if !selected.tracks.isEmpty {
                Text(selected.tracks.sorted().joined(separator:"、")).font(.caption).foregroundStyle(.secondary)
            }
        }.font(.footnote.monospacedDigit())
    }

    private func color(_ strength: Double) -> Color {
        guard strength > 0 else { return Color(red:0.16,green:0.23,blue:0.32) }
        return Color(hue:0.61 - 0.19*min(1,strength),saturation:0.78,brightness:0.52 + 0.48*min(1,strength))
    }

    private func map(_ grid: Grid, maximum: Double, current: Int?) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let ratio = max(1e-9,min((Double(size.width)-20)/region.extent.x,(Double(size.height)-20)/region.extent.y))
            let center = region.extent / 2
            let x = CGFloat(region.extent.x * ratio / 16)
            let y = CGFloat(region.extent.y * ratio / 16)
            Canvas { context, _ in
                func location(_ xy: XY) -> CGPoint {
                    CGPoint(x:size.width/2 + CGFloat((xy.x-center.x)*ratio),
                            y:size.height/2 - CGFloat((xy.y-center.y)*ratio))
                }
                var border = Path()
                border.addLines(region.outline.map(location))
                border.closeSubpath()
                context.fill(border,with:.color(.white.opacity(0.06)))
                context.drawLayer { layer in
                    layer.clip(to:border)
                    for cell in grid.cells {
                        let p = location(region.cells[cell.id])
                        let rect = CGRect(x:p.x-x,y:p.y-y,width:2*x,height:2*y)
                        let metric = showWait ? cell.timeline.maxWait : Double(cell.timeline.visits.count)
                        let path = Path(rect.insetBy(dx:min(0.5,x/4),dy:min(0.5,y/4)))
                        layer.fill(path,with:.color(color(maximum > 0 ? metric/maximum : 0)))
                        if cell.id == current { layer.stroke(path,with:.color(.white),lineWidth:2) }
                    }
                }
                context.stroke(border,with:.color(.cyan),lineWidth:1)
            }
            .background(Color(red:0.03,green:0.08,blue:0.16),in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { event in
                let q = center + XY(Double(event.location.x-size.width/2),Double(size.height/2-event.location.y))/ratio
                marker = grid.cells.first(where:{ cell in
                    let delta = region.cells[cell.id] - q
                    return abs(delta.x) <= region.extent.x/16 && abs(delta.y) <= region.extent.y/16
                })?.id ?? marker
            })
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("区域重访采样图，可在下方选择采样点")
            .accessibilityValue("\(grid.covered) / \(grid.cells.count) 个点有覆盖")
        }.frame(height:226)
    }
}
