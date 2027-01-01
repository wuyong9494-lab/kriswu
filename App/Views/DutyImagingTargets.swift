import SwiftUI
import UniformTypeIdentifiers
import MapKit

@MainActor
struct DutyImagingTargets: View {
    typealias Site = DutyGlobe.Station
    private enum Kind: String, CaseIterable {
        case single = "单点", multiple = "多点", rectangle = "矩形", polygon = "多边形"
    }
    let stations: [Site]
    let done: (DutyImagingScope) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks
    @State private var mode: Kind
    @State private var sites: [Site]
    @State private var lat = ""
    @State private var lon = ""
    @State private var height = ""
    @State private var openMap = false
    @State private var mapPrompt = false
    @State private var openPlaces = false
    @State private var importing = false
    @State private var message: String?
    @FocusState private var typing: Bool

    init(initial: DutyImagingScope, stations: [Site], done: @escaping (DutyImagingScope) -> Void) {
        self.stations = stations
        self.done = done
        if let area = initial.region {
            _mode = State(initialValue: .polygon)
            _sites = State(initialValue: Self.label(area.vertices))
        } else {
            _mode = State(initialValue: initial.points.count > 1 ? .multiple : .single)
            _sites = State(initialValue: initial.points)
        }
    }

    private var outline: [DutyGlobe.Point] {
        let list = sites.map(\.point)
        if mode == .rectangle, list.count == 2 { return DutyImagingRegion.rectangle(list[0], list[1]) }
        return mode == .polygon ? list : []
    }

    private var helper: String {
        switch mode {
        case .single: return "新点会替换当前坐标。"
        case .multiple: return "按顺序添加，最多 64 个点。"
        case .rectangle: return "依次选择两个对角点。先删除不需要的原点。"
        case .polygon: return "按边界顺序选点，自动闭合。区域宽高各不超过 500 km。"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("目标类型", selection: $mode) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if openMap {
                        ImagingDrawingMap(sites: sites, outline: outline) { point in
                            accept(point)
                        }.frame(height: 280).listRowInsets(EdgeInsets())
                    }
                    shortcuts
                } footer: {
                    Text((openMap ? "轻点地图加点。 " : "") + helper)
                }
                Section {
                    coordinate("纬度", value: $lat)
                    coordinate("经度", value: $lon)
                    coordinate("椭球高（米）", value: $height)
                    Button(mode == .single ? "使用输入坐标" : "添加输入坐标") { entered() }
                        .accessibilityIdentifier("duty.imaging.manual")
                } header: { Text("WGS84 · 十进制度，南纬西经为负") }
                Section {
                    if !stations.isEmpty {
                        Menu {
                            ForEach(stations) { site in
                                Button(site.name) { accept(site.point, name: site.name) }
                            }
                        } label: { Label("从地面站选择", systemImage: "antenna.radiowaves.left.and.right") }
                    }
                    Button { importing = true } label: { Label("从 GeoJSON 替换选点", systemImage: "doc.badge.plus") }
                } footer: {
                    Text("本机读取 WGS84 单点、点集或一个无孔多边形。文件上限 256 KB。")
                }
                Section {
                    ForEach(Array(sites.enumerated()), id: \.offset) { i, site in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(site.name).font(.headline)
                                Text(site.point.orbitLabel + String(format: " · %.0f m",site.point.altitude*1000))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                if sites.indices.contains(i) { sites.remove(at: i) }
                            } label: {
                                Image(systemName: "minus.circle").frame(width: 44, height: 44)
                            }.buttonStyle(.borderless).accessibilityLabel("删除第 \(i+1) 个点")
                        }
                    }
                } header: {
                    HStack {
                        Text("已选 \(sites.count) 个点")
                        Spacer()
                        if !sites.isEmpty { Button("清空本次选择") { sites = [] } }
                    }
                }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("成像目标").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { finish() }.accessibilityIdentifier("duty.imaging.targets.done")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { typing = false }
                }
            }
            .alert("启用卫星地图选点？", isPresented: $mapPrompt) {
                Button("取消", role: .cancel) {}
                Button("允许本次查看") { openMap = true }
            } message: {
                Text("Apple 地图会收到浏览区域的图块请求。仅使用获准联网的位置，敏感地点请离线输入。")
            }
            .alert("请核对目标", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了") { message = nil }
            } message: { Text(message ?? "") }
            .sheet(isPresented: $openPlaces) {
                DutyGlobePlaces { site in accept(site.point, name: site.name) }.environmentObject(bookmarks)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
                switch result {
                case .success(let url): read(url)
                case .failure: message = "文件无法打开。"
                }
            }
        }.privacySensitive()
    }

    private var shortcuts: some View {
        HStack {
            Button { openPlaces = true } label: {
                Label("查地点", systemImage: "magnifyingglass").frame(minHeight: 44)
            }
            Spacer()
            Button {
                if openMap { openMap = false } else { mapPrompt = true }
            } label: {
                Label(openMap ? "收起地图" : "地图绘制", systemImage: "map").frame(minHeight: 44)
            }
            if !sites.isEmpty {
                Button { _ = sites.popLast() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                }.accessibilityLabel("撤销上一个点")
            }
        }.buttonStyle(.borderless)
    }

    private func coordinate(_ title: String, value: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: value).multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation).focused($typing)
        }
    }
    private func entered() {
        func number(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-"))
        }
        guard let a = number(lat), let b = number(lon), let c = number(height.isEmpty ? "0" : height) else {
            message = "请输入完整的经纬度，高度可留空。"; return
        }
        accept(.init(latitude: a, longitude: b, altitude: c/1000))
    }
    private func accept(_ point: DutyGlobe.Point, name: String? = nil) {
        guard DutyImagingRegion.valid(point) else { message = "请核对纬度、经度和椭球高（−500 至 10000 米）。"; return }
        let item = Site(name: name ?? (mode == .single ? "成像点" : "目标 \(sites.count + 1)"), point: point)
        if mode == .single { sites = [item] }
        else if sites.count < (mode == .rectangle ? 2 : 64) { sites.append(item) }
        else { message = "点数已达上限，请撤销一个点再添加。"; return }
        typing = false
        lat = ""; lon = ""; height = ""
    }

    private static func label(_ points: [DutyGlobe.Point]) -> [Site] {
        points.enumerated().map { Site(name: "目标 \($0.offset + 1)", point: $0.element) }
    }

    private func finish() {
        if !lat.isEmpty || !lon.isEmpty || !height.isEmpty {
            entered()
            guard lat.isEmpty, lon.isEmpty, height.isEmpty else { return }
        }
        switch mode {
        case .single, .multiple:
            guard !sites.isEmpty && (mode == .multiple || sites.count == 1) else {
                message = "请核对点数，单点模式只能选择一个点。"; return
            }
            let valid = Set(sites.map(\.name)).count == sites.count ? sites : Self.label(sites.map(\.point))
            done(.init(points: valid))
        case .rectangle, .polygon:
            if mode == .rectangle && sites.count != 2 { message = "矩形需两个对角点。"; return }
            do {
                let region = try DutyImagingRegion(outline)
                done(.init(points: [], region: region))
            } catch { message = error.localizedDescription; return }
        }
        dismiss()
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let stream = try? FileHandle(forReadingFrom: url) else { throw DutyImaging.Issue("无法读取文件。") }
            defer { try? stream.close() }
            let bytes = try stream.read(upToCount: DutyImagingImport.maxBytes+1) ?? Data()
            switch try DutyImagingImport.parse(bytes) {
            case .points(let points):
                sites = Self.label(points)
                mode = sites.count == 1 ? .single : .multiple
            case .polygon(let area):
                sites = Self.label(area.vertices)
                mode = .polygon
            }
            lat = ""; lon = ""; height = ""
        } catch let issue as DutyImaging.Issue { message = issue.localizedDescription }
        catch { message = "无法读取文件，请检查格式。" }
    }
}

private struct ImagingDrawingMap: UIViewRepresentable {
    let sites: [DutyGlobe.Station]
    let outline: [DutyGlobe.Point]
    let add: (DutyGlobe.Point) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(add: add) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .flat)
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        map.addGestureRecognizer(tap)
        if let point = sites.first?.point {
            map.setRegion(.init(center: .init(latitude: point.latitude, longitude: point.longitude),
                                latitudinalMeters: 50_000, longitudinalMeters: 50_000), animated: false)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.add = add
        map.removeAnnotations(map.annotations)
        map.removeOverlays(map.overlays)
        let annotations = sites.enumerated().map { i, site in
            let pin = MKPointAnnotation()
            pin.coordinate = .init(latitude: site.point.latitude, longitude: site.point.longitude)
            pin.title = "\(i+1)"
            return pin
        }
        map.addAnnotations(annotations)
        guard outline.count > 2 else { return }
        // Unwrap near ±180° in the map projection instead of drawing through Greenwich.
        var points: [MKMapPoint] = []
        for point in outline {
            var position = MKMapPoint(.init(latitude: point.latitude, longitude: point.longitude))
            if let last = points.last {
                let width = MKMapRect.world.size.width
                if position.x - last.x > width / 2 { position.x -= width }
                if last.x - position.x > width / 2 { position.x += width }
            }
            points.append(position)
        }
        map.addOverlay(MKPolygon(points: points, count: points.count))
    }

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate {
        var add: (DutyGlobe.Point) -> Void
        init(add: @escaping (DutyGlobe.Point) -> Void) { self.add = add }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let map = recognizer.view as? MKMapView else { return }
            let coordinate = map.convert(recognizer.location(in: map), toCoordinateFrom: map)
            add(.init(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polygon = overlay as? MKPolygon else { return MKOverlayRenderer(overlay: overlay) }
            let view = MKPolygonRenderer(polygon: polygon)
            view.lineWidth = 2
            view.strokeColor = .systemYellow
            view.fillColor = UIColor.systemYellow.withAlphaComponent(0.22)
            return view
        }
    }
}
