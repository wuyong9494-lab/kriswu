import SwiftUI

/// Miniature spherical graticule with the chosen geographic position on the
/// visible hemisphere. Keep the textual coordinate available for VoiceOver.
struct ImagingPinCompass: View {
    let point: DutyGlobe.Point

    var body: some View {
        Canvas { ctx,size in
            let r = min(size.width,size.height)*0.45
            let x = size.width*0.5, y = size.height*0.5
            let outline = Path(ellipseIn:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
            ctx.fill(outline,with:.color(.blue.opacity(0.16)))
            ctx.stroke(outline,with:.color(.cyan.opacity(0.6)),lineWidth:1)
            let meridians: [CGFloat] = [0.35,0.75]
            for f in meridians {
                let path = Path(ellipseIn:CGRect(x:x-r*f,y:y-r,width:2*r*f,height:2*r))
                ctx.stroke(path,with:.color(.cyan.opacity(0.4)),lineWidth:0.7)
            }
            for j in -2...2 {
                let dy = CGFloat(j)*r/3, extent = sqrt(r*r-dy*dy)
                var line = Path()
                line.move(to:CGPoint(x:x-extent,y:y+dy))
                line.addLine(to:CGPoint(x:x+extent,y:y+dy))
                ctx.stroke(line,with:.color(.cyan.opacity(0.35)),lineWidth:0.7)
            }
            let lat = point.latitude * Double.pi/180
            let lon = point.longitude.truncatingRemainder(dividingBy:180)
            let dx = CGFloat(sin((abs(lon) <= 90 ? lon : lon - (lon > 0 ? 180 : -180))*Double.pi/180)*cos(lat))
            let dot = CGPoint(x:x+r*dx,y:y-r*CGFloat(sin(lat)))
            ctx.fill(Path(ellipseIn:CGRect(x:dot.x-8,y:dot.y-8,width:16,height:16)),with:.color(.cyan.opacity(0.25)))
            let pin = Path(ellipseIn:CGRect(x:dot.x-4,y:dot.y-4,width:8,height:8))
            ctx.fill(pin,with:.color(.cyan))
            ctx.stroke(pin,with:.color(.white),lineWidth:1.3)
        }.accessibilityHidden(true)
    }
}

struct ImagingEvidence: View {
    let row: DutyImaging.Candidate
    let report: DutyImaging.Report

    var body: some View {
        if row.groundSpeed != nil || row.width != nil || row.terrain != nil || report.hasPointing {
            VStack(alignment:.leading,spacing:10) {
                Label("最佳时刻核验",systemImage:"viewfinder").font(.headline)
                Text(row.instant.formatted(date:.abbreviated,time:.standard))
                    .foregroundStyle(.secondary).font(.caption)
                if let speed = row.groundSpeed {
                    LabeledContent("星下点速度",value:String(format:"%.3f km/s",speed))
                }
                if let width = row.width {
                    LabeledContent("幅宽",value:String(format:"%.3f km",width))
                }
                if let area = row.estimatedAreaKM2 {
                    LabeledContent("单景面积估计",value:String(format:"%.3f km²",area))
                    Text("按本次设置的理想视场与椭球地表计算。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if report.hasPointing {
                    Divider()
                    orientation
                }
                if let profile = row.terrain {
                    Divider()
                    ImagingTerrainSection(profile:profile)
                }
            }.font(.subheadline.monospacedDigit()).card()
            .accessibilityIdentifier("duty.imaging.evidence")
        }
    }

    @ViewBuilder private var orientation: some View {
        Label("载荷光轴",systemImage:"scope").font(.headline)
        if let axis = row.pointing {
            LabeledContent("光轴偏离目标",value:String(format:"%.4f°",axis.offset))
            if let inside = axis.inside {
                LabeledContent("目标与理想圆视场",value:inside ? "在视场内" : "超出视场")
                    .foregroundStyle(inside ? DS.Palette.info : DS.Palette.warning)
            }
            if let point = axis.intersection, let miss = axis.missKM {
                LabeledContent("椭球交点",value:point.orbitLabel)
                LabeledContent("地面偏差",value:String(format:"%.3f km",miss))
            } else { Text("光轴与参考椭球无有效交点。").foregroundStyle(.secondary) }
            Text(axis.gap == 0 ? "来自导入记录。" : String(format:"光轴球面插值，原始记录间隔 %.3f 秒。",axis.gap))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("此时刻没有匹配的光轴。请核对卫星名与 UTC 时间，插值跨度最多 10 秒。")
                .font(.footnote).foregroundStyle(DS.Palette.warning)
        }
    }
}

private struct ImagingTerrainSection: View {
    typealias Sample = DutyImagingElevation.Sample
    let profile: DutyImagingElevation.Profile
    @State private var progress = 0.5

    var body: some View {
        Label("地形遮挡",systemImage:"mountain.2").font(.headline)
        LabeledContent("对星视线",value:profile.visibility.rawValue)
        LabeledContent("太阳直射",value:profile.sunlight.rawValue)
        if let contact = profile.firstContact {
            Text(String(format:"首个遮挡采样点距目标 %.3f km",contact))
                .foregroundStyle(DS.Palette.warning)
        }
        let samples = profile.samples
        if samples.count > 1, let last = samples.last, last.distance > 0.00001 {
            let index = Int((progress*Double(samples.count-1)).rounded())
            let selected = samples[index]
            crossSection(samples,extent:last.distance,selected:selected)
                .frame(height:115).accessibilityHidden(true)
            HStack {
                Text("目标")
                Spacer()
                Text(String(format:"%.3f km",last.distance))
            }.font(.caption).foregroundStyle(.secondary)
            Slider(value:$progress,in:0...1,step:1/Double(samples.count-1))
                .accessibilityLabel("地形剖面位置")
                .accessibilityValue(String(format:"%.3f 千米",selected.distance))
                .accessibilityIdentifier("duty.imaging.terrainCursor")
            LabeledContent("水平距离",value:String(format:"%.3f km",selected.distance))
            LabeledContent("地表椭球高",value:String(format:"%.1f m",selected.ground))
                .foregroundStyle(.teal)
            LabeledContent("视线净高",value:String(format:"%.1f m",selected.line-selected.ground))
                .foregroundStyle(selected.line < selected.ground ? DS.Palette.warning : DS.Palette.info)
        }
        Text("蓝线为视线，青色为地形。对星射线在本地高程网格内核验 \(profile.evaluated) 个点，图中保留每段最小净高。采样无法排除格点之间的障碍。")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func crossSection(_ samples:[Sample],extent:Double,selected:Sample) -> some View {
        Canvas { ctx,size in
            let low = samples.map(\.ground).min() ?? 0
            let peak = samples.map { max($0.ground,$0.line) }.max() ?? 0
            func position(_ x:Double,_ v:Double) -> CGPoint {
                CGPoint(x:size.width*CGFloat(x/extent),y:size.height*CGFloat(1-(v-low)/max(1,peak-low)))
            }
            var ground = Path(), ray = Path()
            for s in samples {
                let p = position(s.distance,s.ground), q = position(s.distance,s.line)
                if ground.isEmpty { ground.move(to:p); ray.move(to:q) }
                else { ground.addLine(to:p); ray.addLine(to:q) }
            }
            ctx.stroke(ground,with:.color(.teal),lineWidth:1.5)
            ground.addLine(to:CGPoint(x:size.width,y:size.height))
            ground.addLine(to:CGPoint(x:0,y:size.height))
            ground.closeSubpath()
            ctx.fill(ground,with:.color(.teal.opacity(0.25)))
            ctx.stroke(ray,with:.color(.blue),lineWidth:2)
            var marker = Path()
            marker.move(to:position(selected.distance,low))
            marker.addLine(to:position(selected.distance,peak))
            ctx.stroke(marker,with:.color(.primary),style:StrokeStyle(lineWidth:1,dash:[3,3]))
        }.padding(4).background(.secondary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }
}
