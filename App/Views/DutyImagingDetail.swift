import SwiftUI

@MainActor
struct DutyImagingDetail: View {
    typealias Candidate = DutyImaging.Candidate
    typealias Geometry = DutyImaging.Geometry
    let row: Candidate
    let track: DutyGlobe.Track
    let source: String
    let report: DutyImaging.Report
    let replay: (String, DutyGlobe.Station, Date, DutyOrbitReplay) -> Void
    let ranking: DutyImagingRank
    @Binding var rankedForecast: DutyCloudCover.Snapshot?
    @Environment(\.scenePhase) private var phase
    @State private var offset: Double?
    @State private var weather = false
    @State private var linkedWeather: DutyCloudCover.Snapshot?
    @State private var curve: [Geometry?] = []
    @State private var metric = Curve.roll
    @State private var wholePass = false
    @State private var playing = false

    private enum Curve: String, CaseIterable {
        case roll = "侧摆", pitch = "俯仰", offNadir = "离轴", sun = "太阳"
        func value(_ frame: Geometry) -> Double {
            switch self {
            case .roll: return frame.roll
            case .pitch: return frame.pitch
            case .offNadir: return frame.offNadir
            case .sun: return frame.sunElevation
            }
        }
    }

    private var range: DutyGlobeAccess.Window { wholePass ? row.pass : row.window }
    private var span: Double { range.end.timeIntervalSince(range.start) }
    private var bestOffset: Double { row.instant.timeIntervalSince(range.start) }
    private var position: Double { min(span, max(0, offset ?? bestOffset)) }
    private var instant: Date {
        guard offset != nil else { return row.instant }
        if position >= span { return range.end }
        return range.start.addingTimeInterval(position)
    }

    private var geometry: Geometry? {
        guard offset != nil else { return row.best }
        return DutyImaging.geometry(track: track, target: row.target.point, at: instant)
    }

    private var comparable: [DutyGlobeAccess.Window] {
        let p = row.target.point
        return report.candidates.compactMap { item -> DutyGlobeAccess.Window? in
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
                opportunity
                if ranking.order == .weighted { breakdown }
                timeControls
                DutyExposureTimeline(row:row,track:track,report:report,wholePass:wholePass,
                                     instant:instant,weather:$linkedWeather,
                                     canExport:!source.contains("模拟") && !source.contains("示例")) { time in
                    playing = false
                    offset = min(span,max(0,time.timeIntervalSince(range.start)))
                }
                if let frame {
                    metrics(frame)
                }
                ImagingEvidence(row:row,report:report)
                explanation
            }
            .frame(maxWidth: DS.readableWidth).padding().frame(maxWidth: .infinity)
        }
        .background(AppBackground())
        .navigationTitle("成像几何").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { replay(row.track, row.target, instant, DutyOrbitReplay(candidate: row, region: report.region, wholePass: wholePass, attitude: report.attitude)) } label: {
                Label("在地球回看此刻", systemImage: "globe.asia.australia.fill")
            }
            .buttonStyle(.primaryWide).disabled(frame == nil)
            .accessibilityIdentifier("duty.imaging.replay")
            .frame(maxWidth: DS.readableWidth).padding(.horizontal).padding(.vertical, 9)
            .frame(maxWidth: .infinity).background(.regularMaterial)
        }
        .sheet(isPresented: $weather) {
            DutyCloudCoverPanel(point: row.target.point, selection: instant, windows: comparable, imaging: true,
                                region: report.region, swath: row.swath,
                                connectTimeline:{ value in
                                    linkedWeather = value
                                    if value != nil { weather = false }
                                    else { rankedForecast = nil }
                                })
        }
        .task(id: wholePass) {
            curve = []
            let start = range.start, seconds = span, site = row.target.point
            let task = Task.detached(priority:.userInitiated) { [track] in
                var samples = [Geometry?]()
                for i in 0...96 {
                    guard !Task.isCancelled else { break }
                    let date = start.addingTimeInterval(seconds * Double(i) / 96)
                    samples.append(DutyImaging.geometry(track:track,target:site,at:date))
                }
                return samples
            }
            let samples = await withTaskCancellationHandler(operation:{ await task.value },onCancel:{ task.cancel() })
            if !Task.isCancelled { curve = samples }
        }
        .task(id: playing) {
            while playing && !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
                offset = min(span, position + span / 240)
                if position >= span { playing = false }
            }
        }
        .onChange(of:phase) {
            if $0 != .active { playing = false }
            if $0 == .background { linkedWeather = nil }
        }
        .onDisappear { playing = false }
    }

    private var breakdown: some View {
        TimelineView(.periodic(from:.now,by:15)) { context in
            let total = rankedForecast?.forecast(at:row.instant,now:context.date)?.total
            let contributions = ranking.contributions(for:row,interval:report.interval,cloud:total)
            VStack(alignment:.leading,spacing:8) {
                if let contributions {
                    let score = DutyImagingRank.Criterion.allCases.reduce(0.0) { $0 + (contributions[$1] ?? 0) }
                    DisclosureGroup(String(format:"候选评分   %.1f / 100",score)) {
                        ForEach(DutyImagingRank.Criterion.allCases,id:\.self) { item in
                            if let value = contributions[item] {
                                LabeledContent(item.rawValue,value:String(format:"+%.2f 分",value))
                            }
                        }
                        Text("按窗口开启时间和候选时刻的参数评分，不随拖动改变。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.font(.subheadline.weight(.medium))
                } else {
                    Text("候选时刻未评分").font(.headline)
                    if DutyOpportunity.conflicted(row) { Text("请先核验光轴或地形冲突。") }
                    if (ranking.weights[.cloud] ?? 0) > 0 && total == nil { Text("缺少有效的点位预报。") }
                    if (ranking.weights[.resolution] ?? 0) > 0 && row.groundSampleM == nil { Text("无有效 GSD，请核对焦距与探元尺寸。") }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).monospacedDigit().card()
        }
    }

    private func local(_ time: Date) -> String {
        time.formatted(.dateTime.month().day().hour(.twoDigits(amPM: .omitted)).minute().second().secondFraction(.fractional(3)))
    }

    private var opportunity: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(row.best.direction, systemImage: "scope").font(.headline)
                Spacer()
                Text(imagingDuration(row.duration)).font(.headline).foregroundStyle(DS.Palette.info)
            }
            Label(row.evidenceSummary,systemImage:DutyOpportunity.conflicted(row) ? "exclamationmark.triangle" : "viewfinder")
                .font(.footnote.weight(.medium))
                .foregroundStyle(DutyOpportunity.conflicted(row) ? DS.Palette.warning : DS.Palette.textSecondary)
            LabeledContent("窗口开启", value: local(row.window.start))
            LabeledContent("最小离轴", value: local(row.instant)).foregroundStyle(DS.Palette.info)
            LabeledContent("窗口结束", value: local(row.window.end))
            if row.window.clippedStart || row.window.clippedEnd {
                Text("星历或查询边界截断，窗口可能更长。").foregroundStyle(DS.Palette.warning)
            }
            Divider()
            Text("候选时刻 · UTC").font(.caption).foregroundStyle(.secondary)
            Text(DutySTK.stamp(row.instant))
                .textSelection(.enabled)
        }.font(.subheadline.monospacedDigit()).card()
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
                DutyRollGauge(budget:row.budget(at:frame,limits:report.limits)).padding(.top,6)
                ImagingProjection(geometry:frame).frame(height:148)
            } else {
                Text("此刻没有有效星历方向，或目标已在地平线下。")
            }
            Text(local(instant)).font(.callout.monospacedDigit())
            Text("本机时间 · 横拖旋转视线示意图")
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
            Picker("观察区间", selection: $wholePass) {
                Text("本次成像窗口").tag(false)
                Text("完整可见过境").tag(true)
            }.pickerStyle(.segmented).onChange(of: wholePass) { _ in playing = false; offset = nil }
            Text(local(instant)).font(.headline.monospacedDigit()).padding(.top, 8)
            if instant < row.window.start || instant > row.window.end {
                Text("当前时刻在所选成像窗口外").font(.footnote).foregroundStyle(DS.Palette.warning)
            } else {
                Text(offset == nil ? "候选时刻 · 离轴角最小" : "成像窗口内 · 查看几何变化")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Picker("查看曲线", selection: $metric) {
                ForEach(Curve.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(.top, 5)
            if let frame = geometry {
                Text(metric.rawValue + " " + (metric == .roll ? frame.rollText : angle(metric.value(frame))))
                    .font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(DS.Palette.info)
            }
            ImagingRollCurve(samples: curve.map { $0.map(metric.value) }, fraction: position/max(span,1e-9),
                             first: row.window.start.timeIntervalSince(range.start)/max(span,1e-9),
                             last: row.window.end.timeIntervalSince(range.start)/max(span,1e-9))
                .frame(height: 80).padding(.top, 6)
            Slider(value: Binding(get: { position }, set: { playing = false; offset = $0 }), in: 0...span)
                .accessibilityLabel("查看过境时刻")
                .accessibilityValue(local(instant))
                .accessibilityIdentifier("duty.imaging.scrub")
            HStack {
                Text(imagingDate(range.start))
                Spacer()
                Text(imagingDate(range.end))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack {
                Button("−1 秒") { playing = false; offset = max(0, position - 1) }.frame(minWidth: 44, minHeight: 44)
                Spacer()
                Button {
                    if position >= span { offset = 0 }
                    playing.toggle()
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                }.accessibilityLabel(playing ? "暂停" : "压缩至 12 秒回放")
                Spacer()
                Button("回到最佳点") { playing = false; offset = nil }.frame(minHeight: 44)
                Spacer()
                Button("+1 秒") { playing = false; offset = min(span, position + 1) }.frame(minWidth: 44, minHeight: 44)
            }.font(.callout.weight(.medium))
        }.card()
    }

    private func angle(_ value: Double) -> String { String(format: "%.3f°", value) }

    private func metrics(_ frame: Geometry) -> some View {
        VStack(spacing: 12) {
            if let sensor = row.sensor { payload(frame, sensor) }
            LabeledContent("斜距", value: String(format: "%.2f km", frame.range))
            LabeledContent("轨道高度", value: String(format: "%.2f km", frame.satellite.altitude))
            LabeledContent("目标椭球高", value: String(format: "%.3f m", row.target.point.altitude * 1000))
            if report.usedElevationGrid {
                Text("本地 EPSG:4979 网格双线性插值。遮挡采样见约束时间轴。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("目标入射角", value: angle(frame.incidence))
            LabeledContent("离轴角", value: angle(frame.offNadir))
            LabeledContent("俯仰需求", value: frame.pitchText)
            Divider()
            LabeledContent("太阳高度角", value: angle(frame.sunElevation))
            LabeledContent("太阳方位角", value: frame.sunAzimuth.map(angle) ?? "无定义")
            LabeledContent("地面光照", value: frame.sunElevation > 0 ? "太阳在地平线上方" : "太阳未升起或已落下")
            Text("太阳角为低阶几何近似，未计入大气折射。").font(.caption).foregroundStyle(.secondary)
            Button { playing = false; weather = true } label: {
                HStack {
                    Label(report.region == nil ? "对比同点云量" : "查看区域云量", systemImage: "cloud.sun")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote)
                }.frame(minHeight: 44)
            }
            .accessibilityIdentifier("duty.imaging.weather")
            if let value = linkedWeather, rankedForecast?.received != value.received {
                Button("用于机会排序") { rankedForecast = value }
                    .frame(minHeight:44).accessibilityIdentifier("duty.imaging.rank.link")
                Text("仅在本次列表中匹配同点有效预报，不会额外联网。").font(.caption).foregroundStyle(.secondary)
            }
            if rankedForecast != nil {
                Button("从机会排序中移除此点预报") { rankedForecast = nil }.frame(minHeight:44)
            }
        }.monospacedDigit().card()
    }

    @ViewBuilder private func payload(_ frame: Geometry, _ sensor: DutyImaging.Sensor) -> some View {
        if sensor.rollBias != nil || sensor.pitchBias != nil {
            LabeledContent("扣偏后侧摆", value: angle(frame.roll - (sensor.rollBias ?? 0)))
            LabeledContent("扣偏后俯仰", value: angle(frame.pitch - (sensor.pitchBias ?? 0)))
        }
        if let gsd = sensor.groundSample(at: frame) {
            LabeledContent("此刻 GSD 估计", value: String(format: "%.4f m", gsd))
        }
        if let angle = sensor.halfAngle {
            LabeledContent("半视场", value: self.angle(angle))
            if let swath = row.swath {
                if let duration = sensor.scanSeconds {
                    LabeledContent("候选推扫时长", value: imagingDuration(duration))
                }
                if let value = swath.coveragePercent {
                    LabeledContent("候选景区域占比", value: String(format: "%.2f%%", value))
                }
                Text("覆盖按最小离轴候选时刻计算，不随滑动改变。").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("视场未完整落在参考曲面，无法给出完整足迹。")
                    .font(.caption).foregroundStyle(DS.Palette.warning)
            }
        }
        Divider()
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("计算口径").font(.subheadline.weight(.semibold))
            Text("沿地固轨迹向前看，右摆为正、左摆为负。以 WGS84 星下法线为基准，先取横向侧摆，再取沿轨俯仰。离轴角同时包含两者。")
            if track.simulation == nil && !track.isOEM {
                Text("轨道只有位置，沿轨方向根据相邻位置估算，受采样间隔影响。")
            }
            Text("几何窗口按已设条件求解，安装偏置按角度差近似。光轴和地形独立采样，不改变窗口边界。时间小数位用于核对，实际精度取决于轨道和模型。")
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
    let fraction, first, last: Double
    var body: some View {
        Canvas { context, size in
            let highlight = CGRect(x: size.width * CGFloat(first), y: 0,
                                   width: size.width * CGFloat(last-first), height: size.height)
            context.fill(Path(highlight), with: .color(DS.Palette.info.opacity(0.12)))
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
