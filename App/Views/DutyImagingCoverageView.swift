import SwiftUI

/// Draw the same projected polygons used for the union statistics.
/// Highlight one spacecraft's scenes without changing the analysis result.
struct ImagingRegionSummary: View {
    let region: DutyImagingRegion
    let report: DutyImaging.Report
    let pick: (DutyImaging.Candidate) -> Void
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
                ImagingCoveragePlot(region:region,report:report,coverage:coverage,selected:selected,pick:pick)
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
                Text("按全部 \(coverage.scenes) / \(report.candidates.count) 景估算，白圈为参考点。")
                    .font(.caption).foregroundStyle(.secondary)
                if coverage.scenes < report.candidates.count {
                    Text("部分机会缺视场参数或边缘无法投影，未纳入覆盖。")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                if let plan = coverage.selection {
                    DisclosureGroup((plan.exact ? "最少组合" : "建议组合") + " · \(plan.rows.count) 景") {
                        Text(String(format:"保留联合覆盖 %.2f%%。",plan.percent) +
                             (plan.exact ? "在本次投影与候选集合内证明景数最少。" : "高密度或已达搜索预算，尚未证明最少。") +
                             "不含姿态机动、任务冲突或资源校验。")
                            .font(.footnote).foregroundStyle(.secondary)
                        LazyVStack {
                            ForEach(plan.rows,id:\.self) { i in
                                ImagingSceneLink(row:report.candidates[i],pick:pick)
                            }
                        }
                    }.accessibilityElement(children:.contain).accessibilityIdentifier("duty.imaging.coveragePlan")
                }
                DisclosureGroup("各星新增覆盖") {
                    ForEach(coverage.plan) { item in
                        Button {
                            selected = selected == item.id ? nil : item.id
                        } label: {
                            HStack {
                                Text(item.id)
                                Spacer()
                                VStack(alignment:.trailing) {
                                    Text(String(format:"新增 %.2f%%",item.percent))
                                    if let own = coverage.ownCoverage?[item.id] {
                                        Text(String(format:"单星 %.2f%%",own)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.monospacedDigit()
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

struct ImagingSceneLink: View {
    let row: DutyImaging.Candidate
    let pick: (DutyImaging.Candidate) -> Void
    var body: some View {
        Button { pick(row) } label: {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text(row.track).font(.subheadline.weight(.semibold))
                    Text(imagingDate(row.instant)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Text(row.best.rollText).font(.subheadline.monospacedDigit())
                Image(systemName:"chevron.right").font(.caption)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct ImagingCoveragePlot: View {
    typealias XY = SIMD2<Double>
    let region: DutyImagingRegion
    let report: DutyImaging.Report
    let coverage: DutyImagingCoverage
    let selected: String?
    let pick: (DutyImaging.Candidate) -> Void
    @State private var marker: XY?
    @State private var through: Int?
    @State private var outside = false
    @State private var entries: [Int] = []

    private var end: Int { min(through ?? (coverage.scenes-1),coverage.scenes-1) }
    private var percent: Double { min(100,coverage.increments.prefix(end+1).reduce(0,+)) }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            panel
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) { legend }
                VStack(alignment:.leading,spacing:6) { legend }
            }.font(.caption.weight(.medium))
            HStack {
                Text("第 \(end+1) / \(coverage.scenes) 景")
                Spacer()
                Text(String(format:"累计 %.2f%%",percent)).bold()
            }.font(.subheadline.monospacedDigit())
            if coverage.scenes > 1 {
                Slider(value:Binding(get:{ Double(end) },set:{ through = Int($0.rounded()) }),
                       in:0...Double(coverage.scenes-1),step:1)
                    .accessibilityLabel("按成像结束时间回放覆盖")
                    .accessibilityValue("第 \(end+1) 景")
                    .accessibilityIdentifier("duty.imaging.coveragePlayback")
            }
            let row = report.candidates[coverage.indices[end]]
            Button { pick(row) } label: {
                HStack {
                    Text(row.track)
                    Spacer()
                    Text(imagingDate(row.swath?.end ?? row.instant)).font(.caption.monospacedDigit())
                    Image(systemName:"chevron.right").font(.caption)
                }.frame(minHeight:44)
            }.font(.subheadline.weight(.medium))
            probe
            Divider()
        }
    }

    @ViewBuilder private var legend: some View {
        key("未覆盖",.pink)
        key("单次",.teal)
        key("重复",.orange)
        if selected != nil { key("所选星",.blue) }
    }

    private func key(_ title:String,_ color:Color) -> some View {
        HStack(spacing:4) { Circle().fill(color).frame(width:9,height:9); Text(title) }
    }

    @ViewBuilder private var probe: some View {
        if let marker {
            let point = DutyImagingCoverage.Projection(reference:region.center.point).coordinate(marker)
            let visible = entries.filter { $0 <= end }
            LabeledContent(point.orbitLabel,value:"\(visible.count) 景覆盖")
                .font(.footnote.monospacedDigit())
            if let next = entries.first(where:{ $0 > end }) {
                Button("跳至下次覆盖 · 第 \(next+1) 景") { through = next }.font(.subheadline)
            }
            if !visible.isEmpty {
                DisclosureGroup("查看此处已覆盖的景") {
                    LazyVStack {
                        ForEach(visible,id:\.self) { i in
                            ImagingSceneLink(row:report.candidates[coverage.indices[i]],pick:pick)
                        }
                    }
                }.font(.subheadline)
            }
        } else {
            Text(outside ? "点位超出目标区域，请点选边界内的位置。" : "点选区域内任意位置查看覆盖景，拖动时间轴逐景回看。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var panel: some View {
        GeometryReader { geo in
            let x = coverage.outline.map(\.x), y = coverage.outline.map(\.y)
            let lo = XY(x.min() ?? 0,y.min() ?? 0), hi = XY(x.max() ?? 0,y.max() ?? 0)
            let center = (lo+hi)*0.5
            let ratio = max(1e-12,min(Double(geo.size.width-32)/(hi.x-lo.x),Double(geo.size.height-32)/(hi.y-lo.y)))
            Canvas(rendersAsynchronously:true) { ctx,size in
                draw(&ctx,size:size,center:center,ratio:ratio)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(red:0.04,green:0.08,blue:0.15),in:RoundedRectangle(cornerRadius:16))
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { event in
                let dx = Double(event.location.x-geo.size.width/2)
                let dy = Double(geo.size.height/2-event.location.y)
                let location = center + XY(dx,dy)/ratio
                let hits = coverage.hits(at:location)
                outside = hits == nil
                marker = outside ? nil : location
                entries = hits ?? []
            })
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("联合覆盖图")
            .accessibilityValue(String(format:"第 %d 景，累计 %.2f%%",end+1,percent))
            .accessibilityHint("双击检查参考点")
            .accessibilityAction {
                marker = .zero
                entries = coverage.hits(at:.zero) ?? []
                outside = false
            }
            .accessibilityIdentifier("duty.imaging.coverageMap")
        }.frame(height:228)
    }

    private func draw(_ ctx:inout GraphicsContext,size:CGSize,center:XY,ratio:Double) {
        func screen(_ xy:XY) -> CGPoint {
            let p = (xy-center)*ratio
            return CGPoint(x:size.width/2+CGFloat(p.x),y:size.height/2-CGFloat(p.y))
        }
        var outline = Path()
        outline.addLines(coverage.outline.map(screen))
        outline.closeSubpath()
        let count = coverage.scenes > 256 ? 86 : 225
        let height = (size.height-30)/CGFloat(count)
        ctx.drawLayer { layer in
            layer.clip(to:outline)
            for j in 0..<count {
                let top = 15+CGFloat(j)*height
                let y = center.y + Double(size.height/2-top-height/2)/ratio
                for slice in coverage.slice(at:y,through:end,track:selected,scene:nil) {
                    let left = screen(XY(slice.left,y)).x, right = screen(XY(slice.right,y)).x
                    let box = CGRect(x:left,y:top,width:right-left,height:height+0.6)
                    let shade: Color = slice.count == 0 ? .pink : (slice.count == 1 ? .teal : .orange)
                    let color: Color = slice.highlight ? .blue : shade
                    layer.fill(Path(box),with:.color(color.opacity(selected == nil || slice.highlight ? 1 : 0.52)))
                }
            }
        }
        ctx.stroke(outline,with:.color(.white.opacity(0.8)),lineWidth:1.1)
        let anchor = screen(.zero)
        let dot = Path(ellipseIn:CGRect(x:anchor.x-4,y:anchor.y-4,width:8,height:8))
        ctx.fill(dot,with:.color(.black.opacity(0.6)))
        ctx.stroke(dot,with:.color(.white),lineWidth:1.8)
        if let marker {
            let p = screen(marker)
            var cursor = Path()
            cursor.move(to:CGPoint(x:p.x-12,y:p.y))
            cursor.addLine(to:CGPoint(x:p.x+12,y:p.y))
            cursor.move(to:CGPoint(x:p.x,y:p.y-12))
            cursor.addLine(to:CGPoint(x:p.x,y:p.y+12))
            ctx.stroke(cursor,with:.color(.black),lineWidth:3)
            ctx.stroke(cursor,with:.color(.white),lineWidth:1.3)
        }
    }
}
