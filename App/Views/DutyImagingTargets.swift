import SwiftUI
import UniformTypeIdentifiers
import MapKit

@MainActor
struct DutyImagingTargets: View {
    typealias Site = DutyGlobe.Station
    private enum Kind: String, CaseIterable {
        case single = "单点", multiple = "多点", line = "线路", circle = "圆形", rectangle = "矩形", polygon = "多边形"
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
    @State private var spacing = "5"
    @State private var radius = ""
    @State private var openMap = false
    @State private var mapPrompt = false
    @State private var openPlaces = false
    @State private var importing = false
    @State private var importingGrid = false
    @State private var loadingGrid = false
    @State private var elevation: DutyImagingElevation?
    @State private var message: String?
    @FocusState private var typing: Bool

    init(initial: DutyImagingScope, stations: [Site], done: @escaping (DutyImagingScope) -> Void) {
        self.stations = stations
        self.done = done
        _elevation = State(initialValue: initial.elevation)
        if let route = initial.route {
            _mode = State(initialValue:.line)
            _sites = State(initialValue:route.vertices)
            _spacing = State(initialValue:String(route.step))
        } else if let region = initial.region, let km = region.circleRadiusKM {
            _mode = State(initialValue:.circle)
            _sites = State(initialValue:[region.center])
            _radius = State(initialValue:String((km * 1_000_000_000).rounded() / 1_000_000_000))
        } else if let area = initial.region {
            _mode = State(initialValue: .polygon)
            _sites = State(initialValue: Self.label(area.vertices))
        } else {
            _mode = State(initialValue: initial.points.count > 1 ? .multiple : .single)
            _sites = State(initialValue: initial.points)
        }
    }

    private var outline: [DutyGlobe.Point] {
        let list = sites.map(\.point)
        if mode == .circle, let area = try? circle() { return area.vertices }
        if mode == .rectangle, list.count == 2 { return DutyImagingRegion.rectangle(list[0], list[1]) }
        return mode == .polygon || mode == .line ? list : []
    }

    private func circle() throws -> DutyImagingRegion {
        guard sites.count == 1, let point = sites.first?.point, let km = try imagingNumber(radius) else {
            throw DutyImaging.Issue("请选择一个圆心并输入半径。")
        }
        return try DutyRevisit.circle(center:point, radiusKM:km)
    }

    private var helper: String {
        switch mode {
        case .single: return "新点会替换当前坐标。"
        case .circle: return "选一个圆心，输入半径 0.1 至 240 km。边界会以多边形近似，须在南北纬 85° 以内。"
        case .multiple: return "按顺序添加，最多 64 个点。"
        case .line: return "按顺序添加线路节点，保留折点并分段采样，最多 64 个采样点。"
        case .rectangle: return "依次选择两个对角点。先删除不需要的原点。"
        case .polygon: return "按边界顺序选点，自动闭合。区域宽高各不超过 500 km。"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                inputSections
                elevationControls
                selectedSites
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
            .disabled(loadingGrid)
            .overlay { if loadingGrid { ProgressView("读取高程网格").padding().background(.regularMaterial) } }
            .fileImporter(isPresented: $importing, allowedContentTypes: importingGrid ? [.json] : [.json, .data]) { result in
                switch result {
                case .success(let url) where importingGrid: readGrid(url)
                case .success(let url): read(url)
                case .failure: message = "文件无法打开。"
                }
            }
        }.privacySensitive()
    }

    @ViewBuilder private var inputSections: some View {
        Section {
            Picker("目标类型", selection: $mode) {
                ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).accessibilityIdentifier("duty.imaging.shape")
            if mode == .circle {
                coordinate("圆形半径（km）",value:$radius)
                if let area = try? circle() {
                    Text(String(format:"估算面积 %.3f km²",area.ellipsoidAreaKM2))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if mode == .line {
                coordinate("采样间距（km）",value:$spacing)
                if let step = try? imagingNumber(spacing), let route = try? DutyImagingRoute(sites,step:step) {
                    Text(String(format:"全长 %.2f km · %d 个采样点", route.kilometres,route.targets.count))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if openMap {
                ImagingDrawingMap(sites: sites, outline: outline, line:mode == .line) { point in
                    accept(point)
                }.frame(height: 280).listRowInsets(EdgeInsets())
            }
            shortcuts
        } footer: {
            Text((openMap ? "轻点地图加点。 " : "") + helper)
            if openMap && sites.contains(where:{ abs($0.point.latitude) > 85 }) {
                Text("地图不绘制纬度超过 85° 的点位，输入坐标仍保留。")
            }
        }
        Section {
            coordinate("纬度", value: $lat)
            coordinate("经度", value: $lon)
            coordinate("椭球高（米）", value: $height)
            Button(mode == .circle ? "设为圆心" : mode == .single ? "使用输入坐标" : "添加输入坐标") { entered() }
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
            Button { importingGrid = false; importing = true } label: {
                Label("导入目标文件并替换选点", systemImage: "doc.badge.plus")
            }.accessibilityIdentifier("duty.imaging.importTargets")
        } footer: {
            Text("WGS84 · GeoJSON、二维 KML 或 KMZ 支持点集、单条线路或单个无孔区域。CSV 点集表头 latitude,longitude，可选 height_m。文件上限 256 KB。")
        }
    }

    private var selectedSites: some View {
        Section {
            ForEach(Array(sites.enumerated()), id: \.offset) { i, site in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(site.name).font(.headline)
                        Text(site.point.orbitLabel + String(format: " · %.0f m",site.point.altitude*1000))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        if isPointMode, let elevation {
                            if let value = elevation.heightMetres(at: site.point) {
                                Text(String(format: "网格椭球高 %.3f m", value))
                                    .font(.caption.monospacedDigit()).foregroundStyle(DS.Palette.info)
                            } else {
                                Text("网格范围外").font(.footnote).foregroundStyle(DS.Palette.warning)
                            }
                        }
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

    private var isPointMode: Bool { mode == .single || mode == .multiple || mode == .line }

    private var elevationControls: some View {
        Section {
            if isPointMode {
                Button { importingGrid = true; importing = true } label: {
                    Label(elevation == nil ? "导入本地高程网格" : "替换本次高程网格", systemImage: "mountain.2")
                }.accessibilityIdentifier("duty.imaging.importElevation")
                if let elevation {
                    LabeledContent("已选网格", value: "\(elevation.rows) 行 × \(elevation.columns) 列")
                    Button("改用原始椭球高") { self.elevation = nil }
                }
                DisclosureGroup("网格文件格式") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("JSON，最多 4 MB。WGS84 三维坐标，每行经度变化，每列纬度变化。")
                        Text("crs = EPSG:4979\nrow0_lat_deg、column0_lon_deg 为首节点坐标\ndelta_lat_deg、delta_lon_deg 为行列步长（度）\nellipsoid_height_m 为二维米值数组\nno_data_value 为可选缺测标记")
                            .textSelection(.enabled)
                        Text("每维 2 至 512 个节点。缺测、范围外和大地水准面高程均不使用。")
                    }.font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("区域使用统一参考椭球高。网格仅用于单点或多点。").font(.footnote)
            }
        } header: { Text("高程 · 可选") } footer: {
            Text(isPointMode ? "本次按网格插值获取椭球高，在候选时刻检查星地视线与阳光遮挡。原始坐标不变。" : "不计算起伏地形或遮挡。")
        }
    }

    private func readGrid(_ url: URL) {
        loadingGrid = true
        Task {
            defer { loadingGrid = false }
            do {
                let grid = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let stream = try FileHandle(forReadingFrom: url)
                    defer { try? stream.close() }
                    let bytes = try stream.read(upToCount: DutyImagingElevation.maxBytes+1) ?? Data()
                    return try DutyImagingElevation(data: bytes)
                }.value
                elevation = grid
            } catch let issue as DutyImaging.Issue { message = issue.localizedDescription }
            catch { message = "无法读取高程文件，请检查本机文件权限。" }
        }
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
            try? imagingNumber(text)
        }
        guard let a = number(lat), let b = number(lon), let c = number(height.isEmpty ? "0" : height) else {
            message = "请输入完整的经纬度，高度可留空。"; return
        }
        accept(.init(latitude: a, longitude: b, altitude: c/1000))
    }
    private func accept(_ point: DutyGlobe.Point, name: String? = nil) {
        guard DutyImagingRegion.valid(point) else { message = "请核对纬度、经度和椭球高（−500 至 10000 米）。"; return }
        let item = Site(name: name ?? (mode == .circle ? "圆心" : mode == .single ? "成像点" : "目标 \(sites.count + 1)"), point: point)
        if mode == .single || mode == .circle { sites = [item] }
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
        case .line:
            do {
                guard let step = try imagingNumber(spacing) else { throw DutyImaging.Issue("请填写采样间距。") }
                let line = try DutyImagingRoute(sites,step:step)
                _ = try elevation?.applying(to:line.targets)
                done(.init(points:line.targets,elevation:elevation,route:line))
            } catch { message = error.localizedDescription; return }
        case .single, .multiple:
            guard !sites.isEmpty && (mode == .multiple || sites.count == 1) else {
                message = "请核对点数，单点模式只能选择一个点。"; return
            }
            let valid = Set(sites.map(\.name)).count == sites.count ? sites : Self.label(sites.map(\.point))
            do { _ = try elevation?.applying(to: valid) }
            catch { message = error.localizedDescription; return }
            done(.init(points: valid, elevation: elevation))
        case .circle:
            do {
                let region = try circle()
                done(.init(points:[],region:region))
            } catch { message = error.localizedDescription; return }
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
            switch try DutyImagingImport.read(bytes, extension: url.pathExtension) {
            case .points(let points):
                sites = Self.label(points)
                mode = sites.count == 1 ? (mode == .circle ? .circle : .single) : mode == .line ? .line : .multiple
            case .line(let points):
                sites = Self.label(points)
                mode = .line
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
    let line: Bool
    let add: (DutyGlobe.Point) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(add: add) }

    /// SwiftUI can reconfigure the list cell before it has a valid map size.
    /// Keep the last edits only and release the renderer on dismissal.
    @MainActor final class Host: UIView {
        weak var owner: Coordinator?
        var pending: ImagingDrawingMap?
        private var map: MKMapView?
        private var scheduled = false

        private var usable: Bool {
            window != nil && bounds.width.isFinite && bounds.height.isFinite &&
                bounds.width > 1 && bounds.height > 1
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            schedule()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if usable, let map, map.frame != bounds { map.frame = bounds }
            schedule()
        }

        func schedule() {
            guard usable, owner != nil, pending != nil, !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in self?.render() }
        }

        private func render() {
            scheduled = false
            guard usable, let latest = pending, let owner else { return }
            pending = nil
            if let map {
                latest.draw(on:map)
                return
            }
            let next = MKMapView(frame:bounds)
            map = next
            next.preferredConfiguration = MKHybridMapConfiguration(elevationStyle:.flat)
            next.showsUserLocation = false
            next.isPitchEnabled = false
            next.isRotateEnabled = false
            next.delegate = owner
            let tap = UITapGestureRecognizer(target:owner,action:#selector(Coordinator.tapped(_:)))
            next.addGestureRecognizer(tap)
            addSubview(next)
            next.layoutIfNeeded()
            if let point = latest.sites.first?.point, abs(point.latitude) <= 85 {
                next.setRegion(.init(center:.init(latitude:point.latitude,longitude:point.longitude),
                                     latitudinalMeters:50_000,longitudinalMeters:50_000),animated:false)
            }
            latest.draw(on:next)
        }

        func releaseMap() {
            pending = nil
            owner = nil
            map?.delegate = nil
            map?.removeFromSuperview()
            map = nil
        }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.owner = context.coordinator
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        let owner = context.coordinator
        owner.add = add
        let markers = sites.map { DutyImagingRank.Location($0.point) }
        let boundary = outline.map(DutyImagingRank.Location.init)
        guard markers != owner.markers || boundary != owner.boundary || line != owner.line else { return }
        owner.markers = markers
        owner.boundary = boundary
        owner.line = line
        host.pending = self
        host.schedule()
    }

    static func dismantleUIView(_ host: Host, coordinator: Coordinator) {
        coordinator.add = { _ in }
        host.releaseMap()
    }

    private func draw(on map: MKMapView) {
        map.removeAnnotations(map.annotations)
        map.removeOverlays(map.overlays)
        let annotations = sites.enumerated().compactMap { i, site -> MKPointAnnotation? in
            guard abs(site.point.latitude) <= 85 else { return nil }
            let pin = MKPointAnnotation()
            pin.coordinate = .init(latitude: site.point.latitude, longitude: site.point.longitude)
            pin.title = "\(i+1)"
            return pin
        }
        map.addAnnotations(annotations)
        guard outline.count > (line ? 1 : 2), outline.allSatisfy({ abs($0.latitude) <= 85 }) else { return }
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
        if line { map.addOverlay(MKPolyline(points:points,count:points.count)) }
        else { map.addOverlay(MKPolygon(points: points, count: points.count)) }
    }

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate {
        var markers: [DutyImagingRank.Location]?
        var boundary: [DutyImagingRank.Location]?
        var line = false
        var add: (DutyGlobe.Point) -> Void
        init(add: @escaping (DutyGlobe.Point) -> Void) { self.add = add }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let map = recognizer.view as? MKMapView, map.window != nil, map.delegate === self else { return }
            let coordinate = map.convert(recognizer.location(in: map), toCoordinateFrom: map)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return }
            add(.init(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let line = overlay as? MKPolyline {
                let view = MKPolylineRenderer(polyline:line)
                view.lineWidth = 3
                view.strokeColor = .systemTeal
                return view
            }
            guard let polygon = overlay as? MKPolygon else { return MKOverlayRenderer(overlay: overlay) }
            let view = MKPolygonRenderer(polygon: polygon)
            view.lineWidth = 2
            view.strokeColor = .systemYellow
            view.fillColor = UIColor.systemYellow.withAlphaComponent(0.22)
            return view
        }
    }
}
