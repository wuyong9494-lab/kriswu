import SwiftUI

/// One site, one chosen instant. No location, compass or network permissions.
@MainActor
struct DutySkyView: View {
    let data: DutyGlobe.Dataset
    let source: String
    let anchor: Date
    let minimum: Double
    let replay: (String, DutyGlobe.Station, Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var site: DutyGlobe.Station?
    @State private var instant: Date
    @State private var focus: String
    @State private var searching = false
    @State private var report: DutyGlobeAccess.Report?
    @State private var problem: String?
    @State private var resultKey = ""

    init(data: DutyGlobe.Dataset, source: String, date: Date, target: DutyGlobe.Station?, selected: String,
         minimum: Double, replay: @escaping (String, DutyGlobe.Station, Date) -> Void) {
        self.data = data
        self.source = source
        self.anchor = date
        self.minimum = minimum
        self.replay = replay
        _site = State(initialValue: target ?? data.stations.first)
        _instant = State(initialValue: date)
        _focus = State(initialValue: selected)
    }

    private var key: String {
        guard let site else { return "" }
        return "\(site.point.latitude),\(site.point.longitude),\(site.point.altitude)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    location
                    if let site {
                        let plot = DutySkyPlot(tracks: data.tracks, site: site.point, date: instant, minimum: minimum)
                        diagram(plot, site: site)
                        windows
                        if !plot.above.isEmpty { directions(plot) }
                    } else {
                        Text("先选一个地面位置，查看未来 24 小时从这里能看到的过境卫星。")
                            .foregroundStyle(.secondary)
                    }
                    Text("图顶为真北，中心为天顶。按星历计算几何视线，未计建筑、山体与大气折射。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding().frame(maxWidth: 630)
                .frame(maxWidth: .infinity)
            }
            .appBackground()
            .navigationTitle("天空视图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("duty.sky.close")
                }
            }
            .task(id: key) { await predict(key) }
            .sheet(isPresented: $searching) {
                DutyGlobePlaces { point in
                    site = .init(name: "地图选点", point: point)
                    instant = anchor
                }
            }
        }.privacySensitive()
    }

    private var location: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if !data.stations.isEmpty {
                    Menu {
                        ForEach(data.stations) { station in
                            Button(station.name) { site = station; instant = anchor }
                        }
                    } label: {
                        Label(site?.name ?? "选择地面站", systemImage: "chevron.down.circle")
                            .font(.headline).frame(minHeight: 44)
                    }
                } else if let site { Text(site.name).font(.headline) }
                Spacer()
                Button { searching = true } label: {
                    Label("查地点", systemImage: "magnifyingglass").frame(minHeight: 44)
                }.accessibilityIdentifier("duty.sky.place")
            }
            if let site { Text(site.point.orbitLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
    }

    private func diagram(_ plot: DutySkyPlot, site: DutyGlobe.Station) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(source).font(.caption.weight(.semibold)).foregroundStyle(Color.cyan)
                Spacer()
                Text(instant, format: .dateTime.month().day().hour().minute().second()).font(.subheadline.monospacedDigit())
            }
            ZStack {
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) / 2 - 21
                    guard radius > 0 else { return }
                    func ring(_ ratio: Double) -> Path {
                        let r = radius * CGFloat(ratio)
                        return Path(ellipseIn: CGRect(x: center.x-r, y: center.y-r, width: r*2, height: r*2))
                    }
                    context.fill(ring(1 - minimum/90), with: .color(.cyan.opacity(0.09)))
                    for n in 1...3 {
                        context.stroke(ring(Double(n)/3), with: .color(.white.opacity(n == 3 ? 0.48 : 0.18)), lineWidth: 1)
                    }
                    for index in 0..<8 {
                        let a = Double(index) * .pi / 4
                        var ray = Path()
                        ray.move(to: center)
                        ray.addLine(to: .init(x: center.x + radius * CGFloat(sin(a)), y: center.y - radius * CGFloat(cos(a))))
                        context.stroke(ray, with: .color(.white.opacity(0.16)), lineWidth: 1)
                        if index % 2 == 0 {
                            let label = ["北", "东", "南", "西"][index / 2]
                            let p = CGPoint(x: center.x + (radius+13)*CGFloat(sin(a)), y: center.y - (radius+13)*CGFloat(cos(a)))
                            context.draw(Text(label).font(.caption.bold()).foregroundColor(.white), at: p)
                        }
                    }
                    for item in plot.above.reversed() {
                        let x = center.x + radius * CGFloat(item.offset.x)
                        let y = center.y + radius * CGFloat(item.offset.y)
                        let color: Color = item.id == focus ? .orange : (item.clearsMinimum ? .cyan : .gray)
                        let marker = CGRect(x: x-4, y: y-4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: marker.insetBy(dx: -6, dy: -6)), with: .color(color.opacity(0.26)))
                        context.fill(Path(ellipseIn: marker), with: .color(color))
                    }
                }.accessibilityHidden(true)
                if plot.above.isEmpty {
                    Text(plot.unavailable == data.tracks.count ? "此刻缺少星历" : "此刻地平线上方无卫星")
                        .font(.footnote).padding(6).background(.black.opacity(0.6), in: Capsule())
                }
            }.frame(height: 228)
            Text("达到 \(Int(minimum))° 门限  \(plot.above.filter(\.clearsMinimum).count) 颗")
                .font(.headline).accessibilityIdentifier("duty.sky.count")
            Text("地平线下 \(plot.belowCount) 颗  ·  缺星历 \(plot.unavailable) 颗")
                .font(.caption).foregroundStyle(.white.opacity(0.8))
            if let focused = plot.above.first(where: { $0.id == focus }) {
                Text((focused.azimuth.map { String(format: "方位 %.1f°", $0) } ?? "天顶") + String(format: " · 仰角 %.1f°", focused.elevation))
                    .font(.subheadline.monospacedDigit())
                Button {
                    replay(focused.id, site, instant)
                    dismiss()
                } label: {
                    Label(focused.id + " · 回到地球", systemImage: "globe.asia.australia")
                        .font(.subheadline).frame(minHeight: 44)
                }.foregroundStyle(.orange).accessibilityIdentifier("duty.sky.replay")
            }
            if instant != anchor {
                Button("回到起始时刻") { instant = anchor }.frame(minHeight: 44)
            }
        }.foregroundStyle(.white).padding(14)
            .background(LinearGradient(colors: [Color(red: 0.08, green: 0.16, blue: 0.29), Color(red: 0.035, green: 0.07, blue: 0.15)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 24))
    }

    private var windows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("未来 24 小时 · 最近三次过境").font(.headline)
            Text("从 " + anchor.formatted(.dateTime.year().month().day().hour().minute().second()) + " 起算")
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            if key == resultKey, let problem { Text(problem) }
            else if key == resultKey, let report {
                if !report.unavailable.isEmpty || !report.partial.isEmpty {
                    Text("星历覆盖不全 · 缺失 \(report.unavailable.count) 颗，部分覆盖 \(report.partial.count) 颗")
                        .font(.footnote).foregroundStyle(DS.Palette.warning)
                }
                if report.windows.isEmpty {
                    Text("已覆盖时段内未找到满足门限的窗口。").font(.subheadline)
                } else {
                    Text("共 \(report.windows.count) 个窗口 · 点下方时刻看最高点")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(report.windows.prefix(3)) { window in
                        Divider()
                        Button {
                            focus = window.track
                            instant = window.peak
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(window.track, systemImage: instant == window.peak && focus == window.track ? "checkmark.circle.fill" : "scope")
                                    .font(.headline)
                                Text("最高点 " + window.peak.formatted(.dateTime.month().day().hour().minute().second()))
                                Text(String(format: "最高 %.1f° · %.0f 秒", window.elevation, window.end.timeIntervalSince(window.start)) +
                                     (window.clippedStart || window.clippedEnd ? " · 窗口已截断" : ""))
                                    .foregroundStyle(.secondary)
                            }.font(.subheadline.monospacedDigit()).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        }.accessibilityIdentifier("duty.sky.window")
                    }
                }
            } else { ProgressView("正在计算可见窗口") }
        }.card()
    }

    private func directions(_ plot: DutySkyPlot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("地平线上方").font(.headline)
            ForEach(plot.above) { sight in
                Divider()
                Button {
                    focus = sight.id
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(sight.id, systemImage: sight.id == focus ? "checkmark.circle.fill" : "circle")
                        Text((sight.azimuth.map { String(format: "方位 %.1f°", $0) } ?? "天顶") +
                             String(format: " · 仰角 %.1f° · %.1f km", sight.elevation, sight.rangeKM))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        if !sight.clearsMinimum { Text("低于门限").font(.caption) }
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }.card()
    }

    private func predict(_ request: String) async {
        report = nil
        problem = nil
        guard let site else { return }
        let tracks = data.tracks, span = DutySkyPlot.interval(from: anchor), angle = minimum
        let work = Task.detached(priority: .userInitiated) {
            try DutyGlobeAccess.solve(tracks: tracks, stations: [site], interval: span, minimum: angle)
        }
        do {
            let next = try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
            guard !Task.isCancelled, request == key else { return }
            resultKey = request
            report = next
        } catch {
            guard !Task.isCancelled, request == key else { return }
            resultKey = request
            problem = error.localizedDescription
        }
    }
}
