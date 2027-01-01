import SwiftUI

@MainActor
struct DutyImagingDetail: View {
    typealias Candidate = DutyImaging.Candidate
    typealias Geometry = DutyImaging.Geometry
    let row: Candidate
    let track: DutyGlobe.Track
    let source: String
    let candidates: [Candidate]
    let replay: (String, DutyGlobe.Station, Date) -> Void
    @State private var offset: Double?
    @State private var weather = false
    @State private var curve: [Double?] = []

    private var span: Double { row.window.end.timeIntervalSince(row.window.start) }
    private var bestOffset: Double { row.instant.timeIntervalSince(row.window.start) }
    private var position: Double { min(span, max(0, offset ?? bestOffset)) }
    private var instant: Date {
        guard offset != nil else { return row.instant }
        if position >= span { return row.window.end }
        return row.window.start.addingTimeInterval(position)
    }

    private var geometry: Geometry? {
        guard offset != nil else { return row.best }
        return DutyImaging.geometry(track: track, target: row.target.point, at: instant)
    }

    private var comparable: [DutyGlobeAccess.Window] {
        let p = row.target.point
        return candidates.compactMap { item -> DutyGlobeAccess.Window? in
            let site = item.target.point
            guard site.latitude == p.latitude, site.longitude == p.longitude, site.altitude == p.altitude else { return nil }
            return DutyGlobeAccess.Window(track: item.track, station: item.target, start: item.window.start,
                                          peak: item.instant, end: item.window.end, elevation: 90-item.best.incidence,
                                          rangeKM: item.best.range, clippedStart: item.window.clippedStart,
                                          clippedEnd: item.window.clippedEnd)
        }
    }

    var body: some View {
        let frame = geometry
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heading(frame)
                timeControls
                if let frame {
                    metrics(frame)
                }
                explanation
            }
            .frame(maxWidth: DS.readableWidth).padding().frame(maxWidth: .infinity)
        }
        .background(AppBackground())
        .navigationTitle("成像几何").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { replay(row.track, row.target, instant) } label: {
                Label("在地球回看此刻", systemImage: "globe.asia.australia.fill")
            }
            .buttonStyle(.primaryWide).disabled(frame == nil)
            .accessibilityIdentifier("duty.imaging.replay")
            .frame(maxWidth: DS.readableWidth).padding(.horizontal).padding(.vertical, 9)
            .frame(maxWidth: .infinity).background(.regularMaterial)
        }
        .sheet(isPresented: $weather) {
            DutyCloudCoverPanel(point: row.target.point, selection: instant, windows: comparable, imaging: true)
        }
        .task {
            curve = (0...96).map { i in
                let date = row.window.start.addingTimeInterval(span * Double(i) / 96)
                return DutyImaging.geometry(track: track, target: row.target.point, at: date)?.roll
            }
        }
    }

    private func heading(_ frame: Geometry?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("🛰️  " + track.name).font(.headline)
            Text(source + " · " + row.target.name).font(.subheadline).foregroundStyle(.cyan)
            Text(frame?.rollText ?? "无法确定侧摆")
                .font(.system(.largeTitle, design: .rounded).bold()).monospacedDigit()
                .accessibilityIdentifier("duty.imaging.roll")
            if let frame {
                Text("离轴 " + angle(frame.offNadir) + "  ·  俯仰 " + frame.pitchText)
                    .font(.callout.monospacedDigit())
                ImagingProjection(geometry: frame).frame(height: 170)
            } else {
                Text("此刻没有有效星历方向，或目标已在地平线下。")
            }
            Text("几何估算 · 视线示意图，可横向拖动旋转")
                .font(.caption).foregroundStyle(.white.opacity(0.78))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading).padding()
        .background(LinearGradient(colors: [Color(red: 0.035,green: 0.075,blue: 0.16),
                                             Color(red: 0.055, green: 0.20, blue: 0.33)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var timeControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(imagingDate(instant)).font(.headline.monospacedDigit())
            Text(offset == nil ? "候选时刻 · 离轴角最小" : "查看过境过程 · 未套用角度和光照筛选")
                .font(.footnote).foregroundStyle(.secondary)
            ImagingRollCurve(samples: curve, fraction: position/span)
                .frame(height: 78).padding(.top, 8)
            Slider(value: Binding(get: { position }, set: { offset = $0 }), in: 0...span)
                .accessibilityLabel("查看过境时刻")
                .accessibilityValue(imagingDate(instant))
                .accessibilityIdentifier("duty.imaging.scrub")
            HStack {
                Text(row.window.start, style: .time)
                Spacer()
                Text("左负 · 右正")
                Spacer()
                Text(row.window.end, style: .time)
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack {
                Button("−1 秒") { offset = max(0, position - 1) }.frame(minWidth: 52, minHeight: 44)
                Spacer()
                Button("返回候选时刻") { offset = nil }.frame(minHeight: 44)
                Spacer()
                Button("+1 秒") { offset = min(span, position + 1) }.frame(minWidth: 52, minHeight: 44)
            }.font(.callout.weight(.medium))
        }.card()
    }

    private func angle(_ value: Double) -> String { String(format: "%.1f°", value) }

    private func metrics(_ frame: Geometry) -> some View {
        VStack(spacing: 12) {
            LabeledContent("斜距", value: String(format: "%.2f km", frame.range))
            LabeledContent("轨道高度", value: String(format: "%.2f km", frame.satellite.altitude))
            LabeledContent("目标入射角", value: angle(frame.incidence))
            LabeledContent("离轴角", value: angle(frame.offNadir))
            LabeledContent("俯仰需求", value: frame.pitchText)
            Divider()
            LabeledContent("太阳高度角", value: angle(frame.sunElevation))
            LabeledContent("太阳方位角", value: frame.sunAzimuth.map(angle) ?? "无定义")
            LabeledContent("地面光照", value: frame.sunElevation > 0 ? "太阳在地平线上方" : "太阳未升起或已落下")
            Button { weather = true } label: {
                HStack {
                    Label("对比同点云量", systemImage: "cloud.sun")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote)
                }.frame(minHeight: 44)
            }
            .accessibilityIdentifier("duty.imaging.weather")
        }.monospacedDigit().card()
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("计算口径").font(.subheadline.weight(.semibold))
            Text("沿地固轨迹向前看，右摆为正、左摆为负。以 WGS84 星下法线为基准，先取横向侧摆，再取沿轨俯仰。离轴角同时包含两者。")
            Text("结果是对地几何需求，未使用实际姿态、载荷安装角、地形或任务指令。时刻显示到秒，精度受轨道数据和插值影响。")
        }.font(.footnote).foregroundStyle(.secondary)
    }
}

/// Orthographic view of the local right/forward/up coordinates. The target,
/// satellite and ground foot use the current geometric range and look angles.
private struct ImagingProjection: View {
    let geometry: DutyImaging.Geometry
    @State private var rotation = 0.0
    @GestureState private var drag = CGFloat.zero

    var body: some View {
        Canvas { context, size in
            render(&context, size: size)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 8)
            .updating($drag) { value, state, _ in state = value.translation.width }
            .onEnded { value in rotation += Double(value.translation.width) * 0.012 })
        .accessibilityHidden(true)
    }

    private func render(_ ctx: inout GraphicsContext, size: CGSize) {
        let r = DutyGlobe.radians
        let yaw = rotation + Double(drag) * 0.012
        let pitch = geometry.pitch*r, roll = geometry.roll*r
        let h = geometry.satellite.altitude
        let x = geometry.range * cos(pitch) * sin(roll)
        let y = geometry.range * sin(pitch)
        let z = h - geometry.range * cos(pitch) * cos(roll)
        let width = hypot(x, y)
        let elevation = 0.32
        let vertical = max(1, (h + abs(z))*cos(elevation) + 2*width*sin(elevation))
        let scale = max(0, min(Double(size.height-52)/vertical, Double(size.width-86)/max(2*width, 1)))
        let origin = CGPoint(x: size.width/2, y: 21 + CGFloat(h*cos(elevation)*scale))
        func projected(_ right: Double, _ along: Double, _ altitude: Double) -> CGPoint {
            let a = right*cos(yaw) - along*sin(yaw)
            let b = right*sin(yaw) + along*cos(yaw)
            return CGPoint(x: origin.x + CGFloat(a*scale),
                           y: origin.y - CGFloat((altitude*cos(elevation) + b*sin(elevation))*scale))
        }
        let satellite = projected(0,0,h)
        let target = projected(x,y,z)
        let half = max(72, size.width * 0.5 - 12)
        func line(_ from: CGPoint, _ to: CGPoint, _ color: Color, dashed: Bool = false) {
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: dashed ? 1 : 2, dash: dashed ? [4,4] : []))
        }
        var grid = Path()
        for i in -3...3 {
            let offset = CGFloat(i) * 8
            grid.move(to: CGPoint(x: origin.x-half, y: origin.y + offset + 10))
            grid.addQuadCurve(to: CGPoint(x: origin.x+half, y: origin.y + offset + 10),
                              control: CGPoint(x: origin.x, y: origin.y + offset - 10))
        }
        ctx.stroke(grid, with: .color(.cyan.opacity(0.22)), lineWidth: 0.8)
        line(satellite, origin, .cyan, dashed: true)
        line(origin, target, .orange.opacity(0.6), dashed: true)
        line(satellite, target, .orange)
        let dx: CGFloat = target.x < origin.x ? -1 : 1
        func mark(_ p: CGPoint, _ color: Color, _ text: String, side: CGFloat) {
            let dot = CGRect(x: p.x-4, y: p.y-4, width: 8, height: 8)
            ctx.fill(Path(ellipseIn: dot.insetBy(dx: -5, dy: -5)), with: .color(color.opacity(0.2)))
            ctx.fill(Path(ellipseIn: dot), with: .color(color))
            ctx.draw(Text(text).font(.caption.bold()).foregroundColor(color),
                     at: CGPoint(x: p.x+side*28, y: p.y+12))
        }
        mark(origin, .cyan, "星下点", side: -dx)
        mark(target, .orange, "目标点", side: dx)
        ctx.draw(Text("🛰️").font(.system(size: 32)), at: satellite)
    }
}

private struct ImagingRollCurve: View {
    let samples: [Double?]
    let fraction: Double
    var body: some View {
        Canvas { context, size in
            let peak = max(1, samples.compactMap { $0.map(abs) }.max() ?? 1)
            let mid = size.height/2
            var center = Path()
            center.move(to: .init(x: 0, y: mid))
            center.addLine(to: .init(x: size.width, y: mid))
            context.stroke(center, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
            var line = Path()
            var drawing = false
            for i in samples.indices {
                guard let value = samples[i] else { drawing = false; continue }
                let x = CGFloat(i) * size.width/CGFloat(max(1,samples.count-1))
                let y = mid - CGFloat(value / peak) * (mid-3)
                let point = CGPoint(x: x, y: y)
                if drawing { line.addLine(to: point) }
                else { line.move(to: point); drawing = true }
            }
            context.stroke(line, with: .color(DS.Palette.info), lineWidth: 2)
            let column = CGRect(x: size.width*CGFloat(fraction)-1, y: 0, width: 2, height: size.height)
            context.fill(Path(column), with: .color(.orange))
        }.accessibilityHidden(true)
    }
}
