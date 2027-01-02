import SwiftUI
import MapKit

/// Created only after the user enables Apple Maps. All markers and geometry stay in local overlays.
@MainActor
struct DutyGlobeMap: View {
    let frame: DutyGlobeFrame
    let target: DutyGlobe.Point?
    let revision: Int
    let pick: (DutyGlobe.Point) -> Void
    let seek: (Date) -> Void
    let clouds: UIImage?

    let select: (String) -> Void
    let offline: () -> Void

    @Binding var camera: Camera
    let viewport: Viewport
    @State private var load = DutyMapLoad()
    @State private var attempt = 0
    // Retain only value types in the explorer, never a map, delegate or view.
    // A new ground point, satellite or source invalidates the previous region.
    final class Viewport {
        var last: MKCoordinateRegion?
        var revision: Int?
        var pitch: CGFloat = 0
    }

    enum Layer {
        case street, hybrid, satellite

        @MainActor func configuration(relief: Bool) -> MKMapConfiguration {
            switch self {
            case .street:
                let config = MKStandardMapConfiguration(elevationStyle: relief ? .realistic : .flat)
                config.pointOfInterestFilter = .includingAll
                return config
            case .hybrid:
                let config = MKHybridMapConfiguration(elevationStyle: relief ? .realistic : .flat)
                config.pointOfInterestFilter = .includingAll
                return config
            case .satellite:
                return MKImageryMapConfiguration(elevationStyle: relief ? .realistic : .flat)
            }
        }
    }

    struct Camera {
        var layer = Layer.hybrid
        var supplementalNames = false
        var relief = false
        var zoom = 0
        var recenter = 0
        var detail = 0
        var pausedRevision: Int?
    }

    var body: some View {
        let canFollow = target == nil && frame.focus != nil
        let following = canFollow && camera.pausedRevision != revision
        Surface(frame: frame, target: target, revision: revision, camera: camera, following: following,
                pick: pick, seek: seek, clouds: clouds, pause: { camera.pausedRevision = revision },
                generation: load.generation, load: $load, select: select, viewport: viewport, retry: attempt > 0)
            .id(attempt)
            .task(id: load.generation) { [session = load.generation] in
                // A single clock per explicit layer selection. Rendering, network
                // callbacks and camera animation never renew the progress deadline.
                let clock = ContinuousClock()
                let start = clock.now
                do {
                    try await clock.sleep(until: start.advanced(by: .milliseconds(600)))
                    guard !Task.isCancelled, session == load.generation else { return }
                    load.receive(.showProgress, for: session)
                    guard load.phase == .waiting else { return }
                    try await clock.sleep(until: start.advanced(by: .seconds(4)))
                    guard !Task.isCancelled else { return }
                    load.receive(.deadline, for: session)
                } catch { return }
            }
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    layerMenu
                    Divider()
                    Button {
                        camera.pausedRevision = following ? revision : nil
                        if !following { camera.recenter &+= 1 }
                    } label: {
                        Image(systemName: following ? "location.fill" : "scope")
                            .foregroundStyle(following ? Color.accentColor : Color.primary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(following ? "停止跟随星下点" : canFollow ? "跟随星下点" : "回到目标")
                    .accessibilityIdentifier("duty.globe.map.center")
                    Divider()
                    Button { camera.detail &+= 1 } label: {
                        Image(systemName: "viewfinder").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("查看目标附近一公里")
                    .accessibilityIdentifier("duty.globe.map.detail")
                    Divider()
                    Button { camera.zoom += 1 } label: {
                        Image(systemName: "plus").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("放大地图")
                    .accessibilityIdentifier("duty.globe.map.zoomIn")
                    Divider()
                    Button { camera.zoom -= 1 } label: {
                        Image(systemName: "minus").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("缩小地图")
                    .accessibilityIdentifier("duty.globe.map.zoomOut")
                }
                .font(.system(size: 17, weight: .semibold))
                .buttonStyle(.plain)
                .frame(width: 44)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
                .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                .padding(10)
            }
            .overlay(alignment: .bottom) {
                if let center = target ?? frame.focus, !center.visibleOnMercator {
                    Button("极区超出实景范围，切换离线平面", action: offline)
                        .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                        .padding(.horizontal, 10).background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, 55).padding(.bottom, 40)
                }
            }
    }

    private var layerMenu: some View {
        Menu {
            Picker("地图类型", selection: Binding(get: { camera.layer }, set: { layer in
                guard camera.layer != layer else { return }
                load.restart()
                camera.layer = layer
            })) {
                Label("街道", systemImage: "map").tag(Layer.street)
                Label("卫星影像与地名", systemImage: "square.2.layers.3d").tag(Layer.hybrid)
                Label("纯卫星影像", systemImage: "globe.asia.australia").tag(Layer.satellite)
            }
            Divider()
            Toggle("立体地形 · 双指上下调整倾角", isOn: Binding(get: { camera.relief }, set: { enabled in
                guard enabled != camera.relief else { return }
                load.restart()
                camera.relief = enabled
            }))
                .accessibilityIdentifier("duty.world.map.relief")
            Toggle("补充离线地名", isOn: $camera.supplementalNames)
                .accessibilityIdentifier("duty.globe.map.placeNames")
            Divider()
            if load.phase == .interrupted {
                Text("Apple 地图部分请求失败，保留已有画面。可重试或改用离线图。")
            }
            Button {
                load.restart()
                attempt &+= 1
            } label: {
                Label("重试加载底图", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("duty.globe.map.retry")
            Button(action: zoomForImagery) {
                Label("缺图时缩小一级看卫星影像", systemImage: "minus.magnifyingglass")
            }
            .accessibilityIdentifier("duty.globe.map.imageryRetry")
            Button(action: offline) {
                Label("切换离线地图", systemImage: "map")
            }
            .accessibilityIdentifier("duty.globe.map.offline")
            Text("影像、地名和立体地形取决于设备及 Apple 地图当地覆盖。")
        } label: {
            Image(systemName: "square.2.layers.3d").frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if load.phase == .waiting {
                        ProgressView().controlSize(.mini).padding(2)
                            .allowsHitTesting(false)
                            .accessibilityLabel("加载底图")
                            .accessibilityIdentifier("duty.globe.map.loading")
                    } else if load.phase == .interrupted {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.caption).foregroundStyle(DS.Palette.warning)
                            .padding(2).allowsHitTesting(false)
                    }
                }
        }
        .accessibilityLabel(load.phase == .interrupted ? "地图类型，部分请求失败，可重试" : "地图类型")
        .accessibilityValue(layerDescription)
        .accessibilityIdentifier("duty.globe.map.layer")
    }

    private var layerDescription: String {
        let name = camera.layer == .satellite ? "卫星影像" : camera.layer == .hybrid ? "混合" : "街道"
        return load.phase == .waiting ? name + "，加载底图" : name
    }

    private func zoomForImagery() {
        camera.pausedRevision = revision
        camera.layer = .satellite
        camera.supplementalNames = true
        camera.zoom -= 1
        load.restart()
    }

    private struct Surface: UIViewRepresentable {
        let frame: DutyGlobeFrame
        let target: DutyGlobe.Point?
        let revision: Int
        let camera: Camera
        let following: Bool
        let pick: (DutyGlobe.Point) -> Void
        let seek: (Date) -> Void
        let clouds: UIImage?
        let pause: () -> Void
        let generation: Int
        @Binding var load: DutyMapLoad
        let select: (String) -> Void
        let viewport: Viewport
        let retry: Bool

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeUIView(context: Context) -> MapHost {
            let host = MapHost()
            host.owner = context.coordinator
            host.receive(self)
            return host
        }

        func updateUIView(_ host: MapHost, context: Context) {
            host.receive(self)
        }

        static func dismantleUIView(_ host: MapHost, coordinator: Coordinator) {
            host.detach(coordinator)
        }
    }

    /// SwiftUI can update the representable before its first layout. A region
    /// set on a zero-sized map can make the camera projection undefined. Hold
    /// the latest frame until both attachment and layout have occurred.
    @MainActor
    private final class MapHost: UIView {
        weak var owner: Coordinator?
        private var pending: Surface?
        private var scheduled = false
        private var map: MKMapView?

        func receive(_ surface: Surface) {
            pending = surface
            schedule()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            schedule()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.usableForOrbitMap, let map, map.frame != bounds {
                map.frame = bounds
                owner?.scheduleLabels(on:map)
            }
            schedule()
        }

        private func schedule() {
            guard !scheduled, pending != nil, owner != nil, window != nil, bounds.usableForOrbitMap else { return }
            scheduled = true
            // Let the outgoing globe release its renderer. Also avoid entering
            // MapKit delegates from within a SwiftUI update or layout pass.
            DispatchQueue.main.async { [weak self] in self?.displayLatest() }
        }

        private func displayLatest() {
            scheduled = false
            guard let owner, let next = pending, window != nil, bounds.usableForOrbitMap else { return }
            pending = nil
            if let map {
                owner.update(next,on:map)
                return
            }
            let map = MKMapView(frame:bounds)
            self.map = map
            map.showsUserLocation = false
            map.showsScale = true
            map.showsCompass = false
            map.isPitchEnabled = next.camera.relief
            map.isRotateEnabled = false
            map.preferredConfiguration = next.camera.layer.configuration(relief:next.camera.relief)
            map.accessibilityIdentifier = "duty.globe.map.canvas"
            map.accessibilityHint = "长按选点，轻点轨迹跳到相应时刻，拖动停止跟随"
            map.delegate = owner
            owner.installGestures(on:map)
            owner.addPlaces(to:map)
            addSubview(map)
            map.layoutIfNeeded()
            owner.update(next,on:map)
        }

        func detach(_ coordinator: Coordinator) {
            pending = nil
            owner = nil
            coordinator.disconnect(map)
            map?.removeFromSuperview()
            map = nil
        }
    }

    private final class Pin: MKPointAnnotation {
        enum Kind: Hashable {
            case station(String), vehicle, neighbour(String), target, survey(Int)
        }
        let kind: Kind
        var visible = false
        var heading: CGFloat?
        var palette = 0

        init(_ kind: Kind) {
            self.kind = kind
            super.init()
        }
    }

    @MainActor
    private final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var source: Surface?
        private var pins: [Pin.Kind: Pin] = [:]
        private var route: [MKMultiPolyline] = []
        private var styles: [ObjectIdentifier: Int] = [:]
        private var paths = DutyOrbitStrokes()
        private var ray: MKGeodesicPolyline?
        private var payload: MKMultiPolyline?
        private let names = DutyOrbitMapPlaces()
        private var initial = true
        private var labelsScheduled = false
        private var gestures: [UIGestureRecognizer] = []
        private var mosaic: DutyWeatherOverlay?

        init(_ source: Surface) {
            self.source = source
        }

        func disconnect(_ map: MKMapView?) {
            // Stop delegate and gesture callbacks before releasing any data
            // that can be consulted by a renderer or annotation view.
            guard let map else { source = nil; return }
            map.delegate = nil
            source = nil
            for gesture in gestures {
                gesture.delegate = nil
                gesture.removeTarget(self, action:nil)
                map.removeGestureRecognizer(gesture)
            }
            gestures.removeAll()
            names.removeFromSuperview()
            if !pins.isEmpty { map.removeAnnotations(Array(pins.values)) }
            pins.removeAll()
            if !route.isEmpty { map.removeOverlays(route) }
            if let ray { map.removeOverlay(ray) }
            if let payload { map.removeOverlay(payload) }
            if let mosaic { map.removeOverlay(mosaic) }
            route.removeAll()
            styles.removeAll()
            paths = DutyOrbitStrokes()
            ray = nil
            payload = nil
            mosaic = nil
        }

        func addPlaces(to map: MKMapView) {
            names.backgroundColor = .clear
            names.isUserInteractionEnabled = false
            names.isOpaque = false
            names.frame = map.bounds
            names.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            names.isHidden = true
            map.addSubview(names)
        }

        func update(_ next: Surface, on map: MKMapView) {
            guard let previous = source, map.delegate === self,
                  map.window != nil, map.bounds.usableForOrbitMap else { return }
            source = next
            let reliefChanged = initial || previous.camera.relief != next.camera.relief
            let layerChanged = reliefChanged || previous.camera.layer != next.camera.layer
            if layerChanged && !initial {
                map.isPitchEnabled = next.camera.relief
                map.preferredConfiguration = next.camera.layer.configuration(relief:next.camera.relief)
            }
            names.isHidden = !next.camera.supplementalNames
            if next.camera.supplementalNames != previous.camera.supplementalNames { names.setNeedsDisplay() }

            let point = [next.target, next.frame.focus, next.frame.contacts.first?.station.point]
                .compactMap { $0 }.first(where: { CLLocationCoordinate2DIsValid($0.mapCoordinate) })
                ?? DutyGlobe.Point(latitude:32,longitude:111)
            let center = DutyGlobe.Point(latitude:min(85,max(-85,point.latitude)),longitude:point.longitude)
            if initial {
                let width = next.target == nil ? 600_000.0 : 20_000.0
                if next.viewport.revision == next.revision, var restored = next.viewport.last?.validOrbitRegion {
                    if next.following { restored.center = center.mapCoordinate }
                    map.setRegion(restored, animated: false)
                    if next.camera.relief, next.viewport.pitch > 0, next.viewport.pitch.isFinite {
                        let camera = map.camera
                        camera.pitch = next.viewport.pitch
                        map.setCamera(camera, animated:false)
                    }
                    if next.retry { map.accessibilityIdentifier = "duty.globe.map.canvas.restored" }
                } else {
                    let region = MKCoordinateRegion(center: center.mapCoordinate,
                                                    latitudinalMeters: width, longitudinalMeters: width)
                    if let checked = region.validOrbitRegion { map.setRegion(checked, animated: false) }
                }
            }
            if initial || previous.clouds !== next.clouds {
                if let mosaic { map.removeOverlay(mosaic) }
                mosaic = next.clouds?.cgImage.flatMap { DutyWeatherOverlay($0) }
                if let mosaic { map.addOverlay(mosaic, level: .aboveRoads) }
            }
            let frame = next.frame
            if paths.update(frame) || layerChanged || previous.frame.overlayKey != frame.overlayKey {
                refreshRoute(on: map)
            }
            if initial || previous.frame.replay?.id != frame.replay?.id
                || previous.frame.layers.showImaging != frame.layers.showImaging
                || previous.frame.layers.useAttitude != frame.layers.useAttitude
                || (frame.replay != nil && previous.frame.date != frame.date) {
                updateRay(on: map)
            }
            if let mosaic, previous.frame.layers.opacity != frame.layers.opacity {
                map.renderer(for: mosaic)?.alpha = CGFloat(frame.layers.opacity)
            }
            updatePins(on: map)

            let animated = !UIAccessibility.isReduceMotionEnabled
            if initial {
                initial = false
            } else if previous.revision != next.revision || previous.camera.recenter != next.camera.recenter {
                map.setCenter(center.mapCoordinate, animated: animated && !next.following)
            } else if next.following && frame.date != previous.frame.date {
                // Keep tile work bounded when following a satellite at high playback rates.
                let location = map.convert(center.mapCoordinate, toPointTo: map)
                if location.x.isFinite, location.y.isFinite,
                   hypot(location.x - map.bounds.midX, location.y - map.bounds.midY) > 3 {
                    map.setCenter(center.mapCoordinate, animated: false)
                }
            }
            if reliefChanged, next.camera.relief || previous.camera.relief, let angle = map.camera.copy() as? MKMapCamera,
               CLLocationCoordinate2DIsValid(angle.centerCoordinate), angle.centerCoordinateDistance.isFinite,
               angle.centerCoordinateDistance > 0 {
                angle.pitch = next.camera.relief ? 50 : 0
                map.setCamera(angle,animated:animated && previous.camera.relief != next.camera.relief)
            }
            if previous.camera.detail != next.camera.detail {
                let area = MKCoordinateRegion(center:center.mapCoordinate,latitudinalMeters:1000,longitudinalMeters:1000)
                if let checked = area.validOrbitRegion { map.setRegion(checked,animated:animated) }
            }
            if previous.camera.zoom != next.camera.zoom {
                let rect = map.visibleMapRect
                let inset = next.camera.zoom > previous.camera.zoom ? 0.25 : -0.5
                guard rect.validOrbitRect else { return }
                let scaled = rect.insetBy(dx:rect.size.width*inset,dy:rect.size.height*inset)
                if scaled.validOrbitRect { map.setVisibleMapRect(scaled,animated:animated) }
            }
        }

        /// The map shows the changing ground projection. The fixed
        /// candidate footprint remains independent of the replay cursor.
        private func updateRay(on map: MKMapView) {
            guard let source else { return }
            if let ray { map.removeOverlay(ray); self.ray = nil }
            if let payload { map.removeOverlay(payload); self.payload = nil }
            let frame = source.frame
            guard frame.layers.showImaging, let center = frame.projection?.center, let focus = frame.focus else { return }
            let pieces = split(frame.payloadPath)
            if !pieces.isEmpty {
                let boundary = MKMultiPolyline(pieces)
                payload = boundary
                map.addOverlay(boundary, level:.aboveRoads)
            }
            guard focus.visibleOnMercator, center.visibleOnMercator,
                  focus.normal.dot(center.normal) < 1 - 1e-14 else { return }
            let points = [focus.mapCoordinate, center.mapCoordinate]
            let overlay = MKGeodesicPolyline(coordinates: points, count: points.count)
            ray = overlay
            map.addOverlay(overlay, level: .aboveRoads)
        }

        private func split(_ path: [DutyGlobe.Point]) -> [MKPolyline] {
            var result: [MKPolyline] = []
            let world = MKMapRect.world.size.width
            var points: [MKMapPoint] = []
            func append(_ p: MKMapPoint) {
                guard p.x.isFinite, p.y.isFinite else { return }
                if let last = points.last, last.x == p.x && last.y == p.y { return }
                points.append(p)
            }
            func finish() {
                if points.count > 1 { result.append(MKPolyline(points: points, count: points.count)) }
                points.removeAll(keepingCapacity: true)
            }
            for sample in path {
                guard sample.visibleOnMercator else { finish(); continue }
                let point = MKMapPoint(sample.mapCoordinate)
                guard point.x.isFinite, point.y.isFinite else { finish(); continue }
                if let last = points.last, abs(last.x - point.x) > world / 2 {
                    // Split at the two edges in the same projection used for hit testing.
                    let edge = last.x < world / 2 ? 0.0 : world
                    let dx = abs(last.x - edge), span = dx + abs(point.x - (world - edge))
                    let y = span > 0 ? last.y + (point.y - last.y) * dx / span : last.y
                    append(.init(x: edge, y: y))
                    finish()
                    append(.init(x: world - edge, y: y))
                }
                append(point)
            }
            finish()
            return result
        }

        private func refreshRoute(on map: MKMapView) {
            guard let source else { return }
            if !route.isEmpty { map.removeOverlays(route) }
            route.removeAll(keepingCapacity: true)
            styles.removeAll(keepingCapacity: true)
            var segments: [Int: [MKPolyline]] = [:]
            func append(_ path: [DutyGlobe.Point], key: Int) {
                segments[key,default:[]].append(contentsOf:split(path))
            }
            for run in paths.strokes {
                append(run.points.map(\.point), key: run.palette * 2 + (run.past ? 1 : 0))
            }
            for (style, strokes) in source.frame.groundLines {
                for stroke in strokes { append(stroke, key: style.rawValue) }
            }
            // At most two overlays per palette, regardless of pass count.
            for key in segments.keys.sorted(by: >) {
                guard let group = segments[key], !group.isEmpty else { continue }
                let overlay = MKMultiPolyline(group)
                styles[ObjectIdentifier(overlay)] = key
                route.append(overlay)
            }
            if !route.isEmpty { map.addOverlays(route, level: .aboveRoads) }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let source, mapView.delegate === self else { return MKOverlayRenderer(overlay:overlay) }
            if let frame = overlay as? MKMultiPolyline, frame === payload {
                let renderer = MKMultiPolylineRenderer(multiPolyline:frame)
                renderer.strokeColor = source.frame.payloadTint
                renderer.lineWidth = 3
                return renderer
            }
            if let beam = overlay as? MKGeodesicPolyline {
                let renderer = MKPolylineRenderer(polyline: beam)
                renderer.strokeColor = source.frame.payloadTint
                renderer.lineDashPattern = [5, 4]
                renderer.lineWidth = 2
                return renderer
            }
            if let mosaic = overlay as? DutyWeatherOverlay {
                let renderer = DutyWeatherRenderer(overlay: mosaic)
                renderer.alpha = CGFloat(source.frame.layers.opacity)
                return renderer
            }
            guard let path = overlay as? MKMultiPolyline, let key = styles[ObjectIdentifier(path)] else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKMultiPolylineRenderer(multiPolyline: path)
            if let style = DutyOrbitLine(rawValue: key) {
                renderer.strokeColor = source.camera.layer == .street ? style.color.blendedForRoads : style.color
                renderer.lineWidth = style.width
                return renderer
            }
            let past = !key.isMultiple(of: 2)
            let primary = key / 2 == 0
            let tint = DutyOrbitGlyph.color(key / 2)
            renderer.strokeColor = source.camera.layer == .street
                ? tint.blendedForRoads : tint
            renderer.alpha = primary ? (past ? 0.65 : 1) : (past ? 0.2 : 0.39)
            if past { renderer.lineDashPattern = [6, 5] }
            renderer.lineWidth = primary ? 3.4 : 1.8
            renderer.lineJoin = .round
            renderer.lineCap = .round
            return renderer
        }

        private func updatePins(on map: MKMapView) {
            guard let source else { return }
            var active = Set<Pin.Kind>()
            var added = [Pin]()
            func show(_ kind: Pin.Kind, _ point: DutyGlobe.Point, _ title: String, visible: Bool = false,
                      vehicle: DutyGlobeFrame.Vehicle? = nil) {
                guard point.visibleOnMercator else { return }
                active.insert(kind)
                let pin = pins[kind] ?? Pin(kind)
                if pins[kind] == nil || pin.coordinate.latitude != point.latitude || pin.coordinate.longitude != point.longitude {
                    pin.coordinate = point.mapCoordinate
                }
                if let vehicle {
                    pin.palette = vehicle.palette
                    pin.heading = nil
                    if let next = vehicle.forward, next.visibleOnMercator {
                        let origin = MKMapPoint(point.mapCoordinate), end = MKMapPoint(next.mapCoordinate)
                        let dx = (end.x - origin.x).remainder(dividingBy: MKMapRect.world.size.width)
                        let dy = end.y - origin.y
                        if hypot(dx, dy) > 0.001, dx.isFinite, dy.isFinite { pin.heading = CGFloat(atan2(dy, dx)) }
                    }
                }
                let changed = pin.visible != visible || pin.title != title
                pin.visible = visible
                if changed { pin.title = title }
                if pins[kind] == nil {
                    pins[kind] = pin
                    added.append(pin)
                } else if changed, let view = map.view(for: pin) as? MKMarkerAnnotationView {
                    configure(view, for: pin)
                } else if vehicle != nil, let view = map.view(for: pin) as? DutyOrbitMapAnnotation {
                    configureSatellite(view, for: pin)
                }
            }
            var targetName = "选定位置"
            for (index, point) in source.frame.survey.points.enumerated() {
                show(.survey(index), point, "测量点 \(index + 1)")
            }
            for contact in source.frame.contacts where source.frame.shows(contact) {
                let point = contact.station.point
                if let target = source.target, target.latitude == point.latitude, target.longitude == point.longitude, target.altitude == point.altitude {
                    targetName = contact.station.name
                    continue
                }
                show(.station(contact.id), point, contact.station.name, visible: contact.visible)
            }
            if let target = source.target { show(.target, target, targetName) }
            for vehicle in source.frame.vehicles where vehicle.id != source.frame.track?.id {
                show(.neighbour(vehicle.id), vehicle.point, vehicle.id, vehicle: vehicle)
            }
            if let selected = source.frame.vehicles.first(where: { $0.palette == 0 }) {
                show(.vehicle, selected.point, selected.id, vehicle: selected)
            }
            let retired = pins.keys.filter { !active.contains($0) }
            let removed = retired.compactMap { pins.removeValue(forKey:$0) }
            if !removed.isEmpty { map.removeAnnotations(removed) }
            if !added.isEmpty { map.addAnnotations(added) }
            scheduleLabels(on: map)
        }

        private func configureSatellite(_ view: DutyOrbitMapAnnotation, for pin: Pin) {
            let active = pin.palette == 0
            view.update(name: pin.title ?? "", palette: pin.palette, heading: pin.heading)
            view.accessibilityIdentifier = active ? "duty.globe.map.subpoint" : "duty.globe.map.vehicle"
        }

        func scheduleLabels(on map: MKMapView) {
            // didAdd and regionDidChange can run synchronously while MapKit
            // is still installing views. Query views after the batch commits.
            guard !labelsScheduled, map.delegate === self else { return }
            labelsScheduled = true
            DispatchQueue.main.async { [weak self, weak map] in
                guard let self else { return }
                self.labelsScheduled = false
                guard let map, map.delegate === self, map.window != nil, map.bounds.usableForOrbitMap else { return }
                self.positionLabels(on:map)
            }
        }

        private func positionLabels(on map: MKMapView) {
            guard let source else { return }
            var occupied = [CGRect]()
            var items = [(DutyOrbitMapAnnotation, CGPoint)]()
            for pin in pins.values {
                guard let view = map.view(for: pin) else { continue }
                (view as? DutyOrbitMapAnnotation)?.caption.isHidden = true
                let point = map.convert(pin.coordinate, toPointTo: map)
                guard point.x.isFinite, point.y.isFinite else { continue }
                if let orbital = view as? DutyOrbitMapAnnotation {
                    if case .vehicle = pin.kind { items.insert((orbital, point), at: 0) }
                    else { items.append((orbital, point)) }
                }
                occupied.append(CGRect(x: point.x - 21, y: point.y - 21, width: 42, height: 42))
            }
            guard source.frame.labels else { return }
            let limit = max(1, Int(map.bounds.width * map.bounds.height / (items.count > 10 ? 64_000 : 26_000)))
            var used = 0
            for (view, point) in items {
                guard used < limit else { break }
                let size = view.caption.bounds.size
                let rect = CGRect(x: point.x - size.width / 2, y: point.y + 24, width: size.width, height: size.height)
                guard map.bounds.insetBy(dx: 4, dy: 18).contains(rect),
                      !occupied.contains(where: { $0.intersects(rect) }) else { continue }
                used += 1
                view.caption.isHidden = false
                occupied.append(rect.insetBy(dx: -4, dy: -2))
            }
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            scheduleLabels(on: mapView)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if !initial, mapView.delegate === self, mapView.window != nil, mapView.bounds.usableForOrbitMap,
               let area = mapView.region.validOrbitRegion {
                source?.viewport.last = area
                source?.viewport.pitch = mapView.camera.pitch
                source?.viewport.revision = source?.revision
            }
            scheduleLabels(on: mapView)
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            if !names.isHidden { names.setNeedsDisplay() }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard mapView.delegate === self, let pin = annotation as? Pin, pins[pin.kind] === pin else { return nil }
            switch pin.kind {
            case .vehicle, .neighbour:
                let id = "DutyOrbitSatellite"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) as? DutyOrbitMapAnnotation
                    ?? DutyOrbitMapAnnotation(annotation: pin, reuseIdentifier: id)
                view.annotation = pin
                configureSatellite(view, for: pin)
                return view
            default: break
            }
            let id = "OrbitPin"
            let marker = mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: id)
            marker.annotation = pin
            configure(marker, for: pin)
            return marker
        }

        private func configure(_ marker: MKMarkerAnnotationView, for pin: Pin) {
            marker.displayPriority = .required
            marker.titleVisibility = .adaptive
            marker.accessibilityLabel = pin.title
            marker.glyphText = nil
            switch pin.kind {
            case .survey(let index):
                marker.markerTintColor = .systemTeal
                marker.glyphImage = nil
                marker.glyphText = String(index + 1)
                marker.titleVisibility = .hidden
                marker.accessibilityIdentifier = "duty.globe.map.survey"
            case .station:
                marker.markerTintColor = pin.visible ? .systemGreen : .systemIndigo
                marker.glyphImage = UIImage(systemName: pin.visible ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right")
                marker.displayPriority = .defaultHigh
                marker.accessibilityIdentifier = "duty.globe.map.station"
            case .target:
                marker.titleVisibility = .visible
                marker.markerTintColor = .systemRed
                marker.glyphImage = UIImage(systemName: "scope")
                marker.accessibilityIdentifier = "duty.globe.map.target"
            case .neighbour, .vehicle: break  // Dedicated satellite annotation above.
            }
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let source, mapView.delegate === self, mapView.window != nil,
                  let pin = view.annotation as? Pin, pins[pin.kind] === pin else { return }
            mapView.deselectAnnotation(pin, animated: false)
            if case let .station(id) = pin.kind, let contact = source.frame.contacts.first(where: { $0.id == id }) {
                source.pick(contact.station.point)
            } else if case let .neighbour(name) = pin.kind {
                source.select(name)
            }
        }

        func installGestures(on map: MKMapView) {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pick(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(seek(_:)))
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            gestures = [press, tap, pan]
            for gesture in gestures {
                gesture.delegate = self
                gesture.cancelsTouchesInView = false
                map.addGestureRecognizer(gesture)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view, current !== gestureRecognizer.view {
                if current is MKAnnotationView || current is UIControl { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer is UITapGestureRecognizer && (otherGestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .began, let map = gesture.view as? MKMapView,
                  map.delegate === self, map.window != nil else { return }
            source?.pause()
        }

        @objc private func pick(_ gesture: UILongPressGestureRecognizer) {
            guard let source, gesture.state == .began, let map = gesture.view as? MKMapView, map.delegate === self,
                  map.window != nil, map.bounds.usableForOrbitMap else { return }
            let point = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            guard CLLocationCoordinate2DIsValid(point) else { return }
            source.pick(.init(latitude: point.latitude, longitude: point.longitude))
        }

        @objc private func seek(_ gesture: UITapGestureRecognizer) {
            guard let source, let map = gesture.view as? MKMapView, map.delegate === self, map.window != nil,
                  !source.frame.survey.active, map.bounds.usableForOrbitMap, map.visibleMapRect.validOrbitRect else { return }
            let coordinate = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return }
            let tap = MKMapPoint(coordinate)
            let world = MKMapRect.world.size.width
            var radius = 22 * map.visibleMapRect.size.width / Double(map.bounds.width)
            var closest: (id: String, date: Date)?
            // Hit-test each drawn segment even when zoomed in between samples. Wrap X relative to
            // the tap, and reject the opposite seam so a date-line pass cannot be picked in Greenwich.
            for run in paths.strokes {
                for (a, b) in zip(run.points, run.points.dropFirst()) {
                    guard a.point.visibleOnMercator && b.point.visibleOnMercator else { continue }
                    let start = MKMapPoint(a.point.mapCoordinate), end = MKMapPoint(b.point.mapCoordinate)
                    let x = (start.x - tap.x).remainder(dividingBy: world), y = start.y - tap.y
                    let dx = (end.x - tap.x).remainder(dividingBy: world) - x, dy = end.y - start.y
                    guard abs(dx) <= world / 2 else { continue }
                    let lengthSquared = dx * dx + dy * dy
                    let t = lengthSquared == 0 ? 0 : min(1, max(0, -(x * dx + y * dy) / lengthSquared))
                    let distance = hypot(x + t * dx, y + t * dy)
                    if distance < radius {
                        closest = (run.id, a.date.addingTimeInterval(t * b.date.timeIntervalSince(a.date)))
                        radius = distance
                    }
                }
            }
            if let closest {
                if closest.id != source.frame.track?.id { source.select(closest.id) }
                source.seek(closest.date)
            }
        }

        private func publish(_ event: DutyMapLoad.Event, map: MKMapView) {
            // Delegate callbacks may be synchronous inside updateUIView. Capture
            // the source epoch now; do not retag queued events after a layer change.
            guard let generation = source?.generation else { return }
            DispatchQueue.main.async { [weak self, weak map] in
                guard let self, let source = self.source, let map, map.delegate === self,
                      map.window != nil, source.generation == generation else { return }
                var next = source.load
                next.receive(event, for: generation)
                if next != source.load { source.load = next }
            }
        }

        // No loading-start reset: MapKit repeatedly asks for individual tiles
        // during zoom, tracking, and label refresh. Only explicit changes restart.
        func mapViewDidFinishLoadingMap(_ mapView: MKMapView) {
            publish(.loaded, map: mapView)
        }

        func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) {
            guard (error as? URLError)?.code != .cancelled, !(error is CancellationError) else { return }
            publish(.requestFailed, map: mapView)
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            // A partial frame is sufficient to retire the progress indicator.
            publish(fullyRendered ? .rendered : .partialFrame, map: mapView)
        }
    }
}

private extension CGRect {
    var usableForOrbitMap: Bool {
        origin.x.isFinite && origin.y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }
}

private extension MKMapRect {
    var validOrbitRect: Bool {
        origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
            && size.width > 0 && size.height > 0
    }
}

private extension MKCoordinateRegion {
    var validOrbitRegion: MKCoordinateRegion? {
        guard CLLocationCoordinate2DIsValid(center), abs(center.latitude) <= 85.0511287,
              span.latitudeDelta > 0, span.latitudeDelta <= 180,
              span.longitudeDelta > 0, span.longitudeDelta <= 360 else { return nil }
        return self
    }
}

private extension DutyGlobe.Point {
    var visibleOnMercator: Bool { abs(latitude) <= 85.0511287 && CLLocationCoordinate2DIsValid(mapCoordinate) }
    var mapCoordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

private extension UIColor {
    var blendedForRoads: UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return self }
        return UIColor(red: r * 0.59, green: g * 0.59, blue: b * 0.59, alpha: a)
    }
}

/// A custom annotation preserves the native emoji, including on versions
/// where an SF Symbol fallback would otherwise show a navigation pointer.
@MainActor
private final class DutyOrbitMapAnnotation: MKAnnotationView {
    let caption = UILabel()
    private let marker = UIImageView()
    private let headingLayer = CAShapeLayer()
    private var palette: Int?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        collisionMode = .circle
        clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        addSubview(marker)
        marker.isUserInteractionEnabled = false
        marker.center = CGPoint(x: bounds.midX, y: bounds.midY)
        headingLayer.position = marker.center
        headingLayer.strokeColor = UIColor.black.withAlphaComponent(0.7).cgColor
        headingLayer.lineWidth = 1
        layer.addSublayer(headingLayer)
        caption.font = .systemFont(ofSize: 11, weight: .semibold)
        caption.isUserInteractionEnabled = false
        caption.backgroundColor = UIColor(red: 0.025, green: 0.07, blue: 0.16, alpha: 0.84)
        caption.textAlignment = .center
        caption.layer.cornerRadius = 5
        caption.clipsToBounds = true
        caption.isHidden = true
        addSubview(caption)
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        palette = nil
        caption.isHidden = true
        headingLayer.isHidden = true
        accessibilityLabel = nil
    }

    func update(name: String, palette: Int, heading: CGFloat?) {
        let primary = palette == 0
        if self.palette != palette || accessibilityLabel != name {
            self.palette = palette
            accessibilityLabel = name
            displayPriority = primary ? .required : .defaultHigh
            zPriority = primary ? .max : .defaultUnselected
            let icon = DutyOrbitGlyph.icon(palette)
            marker.image = icon
            marker.bounds.size = icon.size
            caption.text = DutyOrbitGlyph.title(name)
            caption.textColor = primary ? DutyOrbitGlyph.color(0) : .white
            let width = min(158, ceil(caption.intrinsicContentSize.width) + 10)
            caption.frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY + 24, width: width, height: 18)
            let r = icon.size.width / 2
            let triangle = UIBezierPath()
            triangle.move(to: CGPoint(x: r + 6, y: 0))
            triangle.addLine(to: CGPoint(x: r, y: -4))
            triangle.addLine(to: CGPoint(x: r, y: 4))
            triangle.close()
            headingLayer.path = triangle.cgPath
            headingLayer.fillColor = DutyOrbitGlyph.color(palette).cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        headingLayer.isHidden = heading == nil
        headingLayer.setAffineTransform(CGAffineTransform(rotationAngle: heading ?? 0))
        CATransaction.commit()
    }
}

/// Optional local labels for regions where the provider has coarse or missing
/// place names. Never geocodes user coordinates and leaves attribution clear.
@MainActor
private final class DutyOrbitMapPlaces: UIView {
    override func draw(_ rect: CGRect) {
        guard let map = superview as? MKMapView, map.window != nil, bounds.usableForOrbitMap,
              let region = map.region.validOrbitRegion else { return }
        let safe = bounds.inset(by: UIEdgeInsets(top: 36, left: 12, bottom: 64, right: 60))
        let span = region.span.longitudeDelta
        let maxRank = span < 4 ? 6 : span < 28 ? 5 : span < 80 ? 4 : 3
        let limit = Int(min(27, max(4, bounds.width * bounds.height / 17_000)))
        var taken: [CGRect] = []
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = .init(width: 0, height: 1)
        for place in DutyWorldPlace.catalog {
            guard place.rank <= maxRank, taken.count < limit else { break }
            guard place.point.visibleOnMercator, abs(place.point.latitude - region.center.latitude) < region.span.latitudeDelta,
                  abs((place.point.longitude - region.center.longitude).remainder(dividingBy: 360)) < span else { continue }
            let p = map.convert(place.point.mapCoordinate, toPointTo: self)
            guard p.x.isFinite, p.y.isFinite, safe.contains(p) else { continue }
            let text = place.name as NSString
            let style: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: place.isCountry ? 13 : 11, weight: .semibold),
                .foregroundColor: UIColor.white, .shadow: shadow
            ]
            let size = text.size(withAttributes: style)
            let box = CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2,
                             width: size.width, height: size.height).integral
            guard safe.contains(box), !taken.contains(where: { $0.intersects(box) }) else { continue }
            UIColor.black.withAlphaComponent(0.42).setFill()
            UIBezierPath(roundedRect: box.insetBy(dx: -4, dy: -2), cornerRadius: 4).fill()
            text.draw(in: box, withAttributes: style)
            taken.append(box.insetBy(dx: -14, dy: -10))
        }
    }
}
