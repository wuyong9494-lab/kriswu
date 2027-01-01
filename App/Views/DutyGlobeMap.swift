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

    @State private var camera = Camera()
    private enum Load: Equatable { case waiting, ready, failed }
    @State private var load = Load.waiting
    @State private var attempt = 0

    private enum Layer {
        case street, hybrid, satellite

        @MainActor var configuration: MKMapConfiguration {
            switch self {
            case .street:
                let config = MKStandardMapConfiguration(elevationStyle: .flat)
                config.pointOfInterestFilter = .excludingAll
                return config
            case .hybrid:
                let config = MKHybridMapConfiguration(elevationStyle: .flat)
                config.pointOfInterestFilter = .excludingAll
                return config
            case .satellite:
                return MKImageryMapConfiguration(elevationStyle: .flat)
            }
        }
    }

    private struct Camera {
        var layer = Layer.satellite
        var zoom = 0
        var recenter = 0
        var detail = 0
        var pausedRevision: Int?
    }

    var body: some View {
        let canFollow = target == nil && frame.focus != nil
        let following = canFollow && camera.pausedRevision != revision
        Surface(frame: frame, target: target, revision: revision, camera: camera, following: following,
                pick: pick, seek: seek, clouds: clouds, pause: { camera.pausedRevision = revision }, load: $load, select: select)
            .id(attempt)
            .task(id: load) {
                guard load == .waiting else { return }
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                if load == .waiting { load = .failed }
            }
            .onChange(of: camera.layer) { _ in load = .waiting }
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    Menu {
                        Picker("地图类型", selection: $camera.layer) {
                            Label("街道", systemImage: "map").tag(Layer.street)
                            Label("混合", systemImage: "square.2.layers.3d").tag(Layer.hybrid)
                            Label("卫星影像", systemImage: "globe.asia.australia").tag(Layer.satellite)
                        }
                        Divider()
                        Button {
                            camera.layer = .satellite
                            camera.zoom -= 1
                        } label: {
                            Label("缺图时缩小一级看卫星影像", systemImage: "minus.magnifyingglass")
                        }
                        Text("各区域影像清晰度由 Apple 地图提供。")
                    } label: {
                        Image(systemName: "square.2.layers.3d").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("地图类型")
                    .accessibilityValue(camera.layer == .satellite ? "卫星影像" : camera.layer == .hybrid ? "混合" : "街道")
                    .accessibilityIdentifier("duty.globe.map.layer")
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
                if load == .failed {
                    VStack(spacing: 0) {
                        Text("底图未就绪").font(.caption.weight(.medium))
                        HStack(spacing: 14) {
                            Button("重试") {
                                load = .waiting
                                attempt &+= 1
                            }.frame(minHeight: 44).accessibilityIdentifier("duty.globe.map.retry")
                            Button("离线地球", action: offline).frame(minHeight: 44)
                        }.font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 10).padding(.top, 6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 52).padding(.bottom, 40)
                } else if load == .waiting {
                    Label("加载底图", systemImage: "clock")
                        .font(.caption).padding(7).background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 40).allowsHitTesting(false)
                        .accessibilityIdentifier("duty.globe.map.loading")
                }
            }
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
        @Binding var load: Load
        let select: (String) -> Void

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeUIView(context: Context) -> MKMapView {
            let map = MKMapView()
            map.showsUserLocation = false
            map.isPitchEnabled = false
            map.isRotateEnabled = false
            map.accessibilityIdentifier = "duty.globe.map.canvas"
            map.accessibilityHint = "长按选点，轻点轨迹跳到相应时刻，拖动停止跟随"
            map.delegate = context.coordinator
            context.coordinator.installGestures(on: map)
            return map
        }

        func updateUIView(_ map: MKMapView, context: Context) {
            context.coordinator.update(self, on: map)
        }

        static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
            map.delegate = nil
        }
    }

    private final class Pin: MKPointAnnotation {
        enum Kind: Hashable {
            case station(String), vehicle, neighbour(String), target
        }
        let kind: Kind
        var visible = false

        init(_ kind: Kind) {
            self.kind = kind
            super.init()
        }
    }

    @MainActor
    private final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var source: Surface
        private var pins: [Pin.Kind: Pin] = [:]
        private var route: [MKPolyline] = []
        private var routeDate: Date?
        private var paths: [[DutyGlobe.Sample]] = []
        private var initial = true
        private var mosaic: DutyWeatherOverlay?

        init(_ source: Surface) {
            self.source = source
        }

        func update(_ next: Surface, on map: MKMapView) {
            let previous = source
            source = next
            let layerChanged = initial || previous.camera.layer != next.camera.layer
            if layerChanged { map.preferredConfiguration = next.camera.layer.configuration }

            if initial || previous.clouds !== next.clouds {
                if let mosaic { map.removeOverlay(mosaic) }
                mosaic = next.clouds?.cgImage.flatMap { DutyWeatherOverlay($0) }
                if let mosaic { map.addOverlay(mosaic, level: .aboveRoads) }
            }
            let frame = next.frame
            if layerChanged || previous.frame.track?.id != frame.track?.id ||
                abs(frame.date.timeIntervalSince(routeDate ?? .distantPast)) >= 90 {
                refreshRoute(on: map)
            }
            updatePins(on: map)

            let center = next.target ?? frame.focus ?? frame.contacts.first?.station.point
                ?? DutyGlobe.Point(latitude: 32, longitude: 111)
            let animated = !UIAccessibility.isReduceMotionEnabled
            if initial {
                let width = next.target == nil ? 600_000.0 : 20_000.0
                map.setRegion(.init(center: center.mapCoordinate, latitudinalMeters: width, longitudinalMeters: width), animated: false)
                initial = false
            } else if previous.revision != next.revision || previous.camera.recenter != next.camera.recenter {
                map.setCenter(center.mapCoordinate, animated: animated && !next.following)
            } else if next.following && frame.date != previous.frame.date {
                map.setCenter(center.mapCoordinate, animated: false)
            }
            if previous.camera.detail != next.camera.detail {
                map.setRegion(.init(center: center.mapCoordinate, latitudinalMeters: 1000, longitudinalMeters: 1000), animated: animated)
            }
            if previous.camera.zoom != next.camera.zoom {
                let rect = map.visibleMapRect
                let inset = next.camera.zoom > previous.camera.zoom ? 0.25 : -0.5
                map.setVisibleMapRect(rect.insetBy(dx: rect.size.width * inset, dy: rect.size.height * inset), animated: animated)
            }
        }

        private func refreshRoute(on map: MKMapView) {
            map.removeOverlays(route)
            route.removeAll(keepingCapacity: true)
            let frame = source.frame
            routeDate = frame.date
            paths = frame.track?.sampledPath(around: frame.date) ?? []
            let world = MKMapRect.world.size.width
            for run in paths {
                var points: [MKMapPoint] = []
                for sample in run {
                    let point = MKMapPoint(sample.point.mapCoordinate)
                    if let last = points.last, abs(last.x - point.x) > world / 2 {
                        // Split at the two edges in the same projection used for hit testing.
                        let edge = last.x < world / 2 ? 0.0 : world
                        let dx = abs(last.x - edge), span = dx + abs(point.x - (world - edge))
                        let y = span > 0 ? last.y + (point.y - last.y) * dx / span : last.y
                        points.append(.init(x: edge, y: y))
                        route.append(MKPolyline(points: points, count: points.count))
                        points = [.init(x: world - edge, y: y)]
                    }
                    points.append(point)
                }
                if points.count > 1 { route.append(MKPolyline(points: points, count: points.count)) }
            }
            map.addOverlays(route, level: .aboveRoads)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let mosaic = overlay as? DutyWeatherOverlay { return DutyWeatherRenderer(overlay: mosaic) }
            guard let path = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: path)
            renderer.strokeColor = source.camera.layer == .street ? .systemBlue : .cyan
            renderer.lineWidth = 3.5
            renderer.lineJoin = .round
            renderer.lineCap = .round
            return renderer
        }

        private func updatePins(on map: MKMapView) {
            var active = Set<Pin.Kind>()
            func show(_ kind: Pin.Kind, _ point: DutyGlobe.Point, _ title: String, visible: Bool = false) {
                active.insert(kind)
                let pin = pins[kind] ?? Pin(kind)
                if pin.coordinate.latitude != point.latitude || pin.coordinate.longitude != point.longitude {
                    pin.coordinate = point.mapCoordinate
                }
                let changed = pin.visible != visible || pin.title != title
                pin.visible = visible
                if changed { pin.title = title }
                if pins[kind] == nil {
                    pins[kind] = pin
                    map.addAnnotation(pin)
                } else if changed, let view = map.view(for: pin) as? MKMarkerAnnotationView {
                    configure(view, for: pin)
                }
            }
            var targetName = "选定位置"
            for contact in source.frame.contacts {
                let point = contact.station.point
                if let target = source.target, target.latitude == point.latitude, target.longitude == point.longitude, target.altitude == point.altitude {
                    targetName = contact.station.name
                    continue
                }
                show(.station(contact.id), point, contact.station.name, visible: contact.visible)
            }
            if let target = source.target { show(.target, target, targetName) }
            for vehicle in source.frame.vehicles where vehicle.id != source.frame.track?.id {
                show(.neighbour(vehicle.id), vehicle.point, vehicle.id)
            }
            if let position = source.frame.focus, let track = source.frame.track {
                show(.vehicle, position, track.name + " · 星下点")
            }
            for key in pins.keys.filter({ !active.contains($0) }) {
                if let pin = pins.removeValue(forKey: key) { map.removeAnnotation(pin) }
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? Pin else { return nil }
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
            switch pin.kind {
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
            case .neighbour:
                marker.displayPriority = .defaultLow
                marker.markerTintColor = .systemTeal
                marker.glyphImage = UIImage(systemName: "location.north.fill")
                marker.accessibilityIdentifier = "duty.globe.map.vehicle"
            case .vehicle:
                marker.markerTintColor = .systemOrange
                marker.glyphImage = UIImage(systemName: "satellite.fill") ?? UIImage(systemName: "location.north.fill")
                marker.accessibilityIdentifier = "duty.globe.map.subpoint"
            }
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let pin = view.annotation as? Pin else { return }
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
            for gesture in [press, tap, pan] {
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
            if gesture.state == .began { source.pause() }
        }

        @objc private func pick(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map = gesture.view as? MKMapView else { return }
            let point = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            guard CLLocationCoordinate2DIsValid(point) else { return }
            source.pick(.init(latitude: point.latitude, longitude: point.longitude))
        }

        @objc private func seek(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView else { return }
            guard map.bounds.width > 0 else { return }
            let coordinate = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return }
            let tap = MKMapPoint(coordinate)
            let world = MKMapRect.world.size.width
            var radius = 22 * map.visibleMapRect.size.width / Double(map.bounds.width)
            var closest: Date?
            // Hit-test each drawn segment even when zoomed in between samples. Wrap X relative to
            // the tap, and reject the opposite seam so a date-line pass cannot be picked in Greenwich.
            for run in paths {
                for (a, b) in zip(run, run.dropFirst()) {
                    let start = MKMapPoint(a.point.mapCoordinate), end = MKMapPoint(b.point.mapCoordinate)
                    let x = (start.x - tap.x).remainder(dividingBy: world), y = start.y - tap.y
                    let dx = (end.x - tap.x).remainder(dividingBy: world) - x, dy = end.y - start.y
                    guard abs(dx) <= world / 2 else { continue }
                    let lengthSquared = dx * dx + dy * dy
                    let t = lengthSquared == 0 ? 0 : min(1, max(0, -(x * dx + y * dy) / lengthSquared))
                    let distance = hypot(x + t * dx, y + t * dy)
                    if distance < radius {
                        closest = a.date.addingTimeInterval(t * b.date.timeIntervalSince(a.date))
                        radius = distance
                    }
                }
            }
            if let closest { source.seek(closest) }
        }

        private func publish(_ state: Load, map: MKMapView) {
            // MapKit can synchronously notify from updateUIView. Ignore detached maps after retry.
            DispatchQueue.main.async { [weak self, weak map] in
                guard let self, let map, map.delegate === self else { return }
                if state == .waiting && self.source.load == .failed { return }
                if self.source.load != state { self.source.load = state }
            }
        }

        func mapViewWillStartLoadingMap(_ mapView: MKMapView) { publish(.waiting, map: mapView) }

        func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) {
            if (error as? URLError)?.code != .cancelled { publish(.failed, map: mapView) }
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            if fullyRendered { publish(.ready, map: mapView) }
        }
    }
}

private extension DutyGlobe.Point {
    var mapCoordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}
