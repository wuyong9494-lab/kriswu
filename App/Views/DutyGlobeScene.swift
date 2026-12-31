import SwiftUI
import SceneKit
import Metal

/// One time sample drives the globe, accessible textual readout and range list together.
struct DutyGlobeFrame {
    struct Vehicle: Identifiable {
        let id: String
        let point: DutyGlobe.Point
    }

    struct Contact: Identifiable {
        var id: String { station.id }
        let station: DutyGlobe.Station
        let elevation: Double?
        let visible: Bool
    }

    let date: Date
    let track: DutyGlobe.Track?
    let vehicles: [Vehicle]
    let focus: DutyGlobe.Point?
    let contacts: [Contact]
    let minimum: Double
    let sunlight: DutyGlobe.Point

    init(data: DutyGlobe.Dataset, name: String, date: Date, minimum: Double) {
        self.minimum = minimum
        self.date = date
        sunlight = DutyGlobe.sun(at: date)
        track = data.tracks.first { $0.id == name }
        vehicles = data.tracks.compactMap { track in
            track.position(at: date).map { Vehicle(id: track.name, point: $0) }
        }
        let position = vehicles.first { $0.id == name }?.point
        focus = position
        contacts = data.stations.map { station in
            let elevation = position?.elevation(at: station.point)
            return Contact(station: station, elevation: elevation, visible: elevation.map { $0 >= minimum } ?? false)
        }
    }
}

struct DutyGlobeCanvas: View {
    let frame: DutyGlobeFrame
    @Binding var following: Bool
    let center: DutyGlobe.Point?
    let centerRevision: Int
    let select: (String) -> Void
    let pickGround: (DutyGlobe.Point) -> Void
    let showPlaces: Bool
    let clouds: UIImage?
    private static let hasGPU = MTLCreateSystemDefaultDevice() != nil

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.12, green: 0.29, blue: 0.55), Color(red: 0.015, green: 0.035, blue: 0.11)],
                           center: .center, startRadius: 68, endRadius: 225)
            Canvas { context, size in
                for i in 0..<160 {
                    let x = CGFloat((i * 503) % 997) * size.width / 997
                    let y = CGFloat((i * i * 31) % 499) * size.height / 499
                    let d = CGFloat(i % 4 + 2) * 0.32
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                                 with: .color(.white.opacity(0.12 + 0.05 * Double(i % 7))))
                }
            }
            if Self.hasGPU {
                DutyGlobeRenderer(frame: frame, following: $following, center: center,
                                  centerRevision: centerRevision, select: select, pickGround: pickGround, showPlaces: showPlaces, clouds: clouds)
            } else {
                VStack {
                    Image("DutyGlobe-earth").resizable().aspectRatio(2, contentMode: .fit)
                        .overlay {
                            if let clouds { Image(uiImage: clouds).resizable().opacity(0.45) }
                        }
                        .overlay {
                            GeometryReader { geo in
                                ForEach(frame.contacts) {
                                    dot($0.station.point, in: geo.size, color: $0.visible ? .mint : .orange)
                                }
                                ForEach(frame.vehicles) {
                                    dot($0.point, in: geo.size, color: $0.id == frame.track?.id ? .white : .cyan)
                                }
                            }
                        }
                    Text("此设备使用平面视图").font(.footnote).foregroundStyle(.white)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.hasGPU ? "三维地球" : "平面地球")
        .accessibilityHint("下方可选择卫星、时间和站点")
    }

    private func dot(_ point: DutyGlobe.Point, in size: CGSize, color: Color) -> some View {
        Circle().fill(color).frame(width: 8, height: 8)
            .position(x: CGFloat((180 + point.longitude) / 360) * size.width,
                      y: CGFloat((90 - point.latitude) / 180) * size.height)
    }
}

private extension DutyGlobe.Vector {
    var scene: SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }
}

private extension DutyGlobe.Point {
    // Keep low orbits legible and high orbits within the initial camera's field of view.
    var vehicle: SCNVector3 { (normal * (1 + min(0.32, max(0.06, altitude / DutyGlobe.radius)))).scene }
    var surface: SCNVector3 { (normal * 1.006).scene }
}

private struct DutyGlobeRenderer: UIViewRepresentable {
    let frame: DutyGlobeFrame
    @Binding var following: Bool
    let center: DutyGlobe.Point?
    let centerRevision: Int
    let select: (String) -> Void
    let pickGround: (DutyGlobe.Point) -> Void
    let showPlaces: Bool
    let clouds: UIImage?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling2X
        view.rendersContinuously = false
        view.isPlaying = false
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.stopFollowing = { if following { following = false } }
        coordinator.select = select
        coordinator.pickGround = pickGround
        coordinator.update(self)
    }

    @MainActor
    final class Coordinator: NSObject {
        private let scene = SCNScene()
        private let camera = SCNNode()
        private let sun = SCNNode()
        private let weather = SCNNode()
        private let labels = DutyPlaceLayer()
        private var lastImage: UIImage?
        private var placeNames = true
        private weak var view: SCNView?
        private var latitude = 32.0
        private var longitude = 111.0
        private var distance = 3.5
        private var centerRevision = -1
        private var satellites: [String: SCNNode] = [:]
        private var sites: [String: SCNNode] = [:]
        private let orbit = SCNNode(), trace = SCNNode(), beams = SCNNode(), rings = SCNNode()
        private var lastOrbitTime: Date?
        private var lastTrack: String?
        private var footprint: Double?
        private var lastSites: [String] = []
        private var lastMask: Double?
        private let selected = UIColor(red: 1, green: 0.81, blue: 0.33, alpha: 1)
        private let sea = UIColor(red: 0.22, green: 0.94, blue: 1, alpha: 1)
        private let contact = UIColor(red: 0.23, green: 1, blue: 0.66, alpha: 1)
        var stopFollowing: (() -> Void)?
        var select: ((String) -> Void)?
        var pickGround: ((DutyGlobe.Point) -> Void)?

        func attach(to view: SCNView) {
            self.view = view
            let root = scene.rootNode
            let earth = SCNNode(geometry: mesh())
            earth.name = "surface"
            root.addChildNode(earth)
            labels.frame = view.bounds
            labels.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            labels.backgroundColor = .clear
            labels.isUserInteractionEnabled = false
            view.addSubview(labels)
            if let layer = earth.geometry?.copy() as? SCNGeometry {
                let material = SCNMaterial()
                material.transparency = 0.45
                material.lightingModel = .constant
                material.writesToDepthBuffer = false
                layer.materials = [material]
                weather.geometry = layer
                weather.scale = SCNVector3(1.002, 1.002, 1.002)
                weather.isHidden = true
                root.addChildNode(weather)
            }
            for (r, alpha) in [(1.008, 0.35), (1.022, 0.10), (1.042, 0.045)] {
                let glow = sphere(r, color: sea.withAlphaComponent(alpha))
                glow.geometry?.firstMaterial?.cullMode = .front
                glow.geometry?.firstMaterial?.writesToDepthBuffer = false
                root.addChildNode(glow)
            }
            sun.light = SCNLight()
            sun.light?.type = .directional
            sun.light?.intensity = 1_180
            root.addChildNode(sun)
            let fill = SCNNode()
            fill.light = SCNLight()
            fill.light?.type = .ambient
            fill.light?.color = UIColor(red: 0.41, green: 0.55, blue: 0.89, alpha: 1)
            fill.light?.intensity = 295
            root.addChildNode(fill)
            for node in [orbit, trace, beams, rings] { root.addChildNode(node) }
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 44
            camera.camera?.zNear = 0.02
            camera.camera?.zFar = 16
            root.addChildNode(camera)
            view.scene = scene
            view.pointOfView = camera
            let pan = UIPanGestureRecognizer(target: self, action: #selector(rotate(_:)))
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(pin(_:))))
            view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:))))
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pick(_:))))
            moveCamera()
        }

        func update(_ renderer: DutyGlobeRenderer) {
            let frame = renderer.frame
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            defer {
                SCNTransaction.commit()
                view?.setNeedsDisplay()
            }
            placeNames = renderer.showPlaces
            if renderer.clouds !== lastImage {
                lastImage = renderer.clouds
                weather.geometry?.firstMaterial?.diffuse.contents = lastImage
                weather.isHidden = lastImage == nil
            }
            sun.position = (frame.sunlight.normal * 4).scene
            sun.look(at: SCNVector3Zero)
            if renderer.centerRevision != centerRevision {
                centerRevision = renderer.centerRevision
                distance = 3.5
                latitude = renderer.center?.latitude ?? 32
                longitude = renderer.center?.longitude ?? 111
            }
            if renderer.following, let point = frame.focus {
                latitude = point.latitude
                longitude = point.longitude
            }
            moveCamera()
            var connections: [[SCNVector3]] = []
            let present = Set(frame.vehicles.map(\.id))
            for id in satellites.keys.filter({ !present.contains($0) }) { satellites.removeValue(forKey: id)?.removeFromParentNode() }
            for vehicle in frame.vehicles {
                let isSelected = vehicle.id == frame.track?.id
                let node = satellites[vehicle.id] ?? sphere(0.023, color: sea)
                if node.parent == nil { scene.rootNode.addChildNode(node) }
                satellites[vehicle.id] = node
                node.position = vehicle.point.vehicle
                node.geometry?.firstMaterial?.diffuse.contents = isSelected ? selected : sea
                let scale: Float = isSelected ? 1.5 : 1
                node.scale = SCNVector3(scale, scale, scale)
            }
            let names = frame.contacts.map(\.id)
            if lastSites != names || lastMask != frame.minimum {
                lastSites = names
                lastMask = frame.minimum
                footprint = nil
            }
            let active = Set(names)
            for id in sites.keys.filter({ !active.contains($0) }) { sites.removeValue(forKey: id)?.removeFromParentNode() }
            for site in frame.contacts {
                let node = sites[site.id] ?? sphere(0.019, color: .white)
                if node.parent == nil { scene.rootNode.addChildNode(node) }
                sites[site.id] = node
                node.position = site.station.point.surface
                node.geometry?.firstMaterial?.diffuse.contents = site.visible ? contact : UIColor.white
                if site.visible, let focus = frame.focus { connections.append([node.position, focus.vehicle]) }
            }
            if let focus = frame.focus {
                connections.append([focus.vehicle, focus.surface])
                let angle = focus.footprintAngle(minimumElevation: frame.minimum)
                if abs((footprint ?? -1) - angle) > 0.0003 {
                    footprint = angle
                    let circles = frame.contacts.map { item in
                        item.station.point.circle(angle: angle).map { ($0 * 1.005).scene }
                    }
                    rings.geometry = lines(circles, color: contact.withAlphaComponent(0.8))
                }
            } else {
                footprint = nil
                rings.geometry = nil
            }
            beams.geometry = lines(connections, color: contact)
            if lastTrack != frame.track?.id || abs(frame.date.timeIntervalSince(lastOrbitTime ?? .distantPast)) > 30 {
                lastTrack = frame.track?.id
                lastOrbitTime = frame.date
                let path = frame.track?.path(around: frame.date) ?? []
                orbit.geometry = lines(path.map { $0.map(\.vehicle) }, color: selected)
                trace.geometry = lines(path.map { $0.map(\.surface) }, color: sea.withAlphaComponent(0.72))
            }
        }

        private func moveCamera() {
            latitude = min(89.9, max(-89.9, latitude))
            let point = DutyGlobe.Point(latitude: latitude, longitude: longitude)
            camera.position = (point.normal * distance).scene
            camera.look(at: SCNVector3Zero)
            labels.display(toward: point.normal, distance: distance, enabled: placeNames)
            view?.setNeedsDisplay()
        }

        @objc private func rotate(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began { stopFollowing?() }
            let delta = pan.translation(in: view)
            pan.setTranslation(.zero, in: view)
            longitude -= Double(delta.x) * 0.16 * (distance - 1)
            latitude += Double(delta.y) * 0.16 * (distance - 1)
            moveCamera()
        }

        @objc private func zoom(_ pinch: UIPinchGestureRecognizer) {
            distance = min(6, max(1.10, 1 + (distance - 1) / max(0.1, Double(pinch.scale))))
            pinch.scale = 1
            moveCamera()
        }

        @objc private func pin(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let view else { return }
            let hits = view.hitTest(press.location(in: view), options: [
                .searchMode: SCNHitTestSearchMode.all.rawValue, .backFaceCulling: true
            ])
            guard let hit = hits.filter({ $0.node.name == "surface" }).min(by: { $0.distance < $1.distance }) else { return }
            let p = hit.worldCoordinates
            pickGround?(DutyGlobe.Vector(x: Double(p.x), y: Double(p.y), z: Double(p.z)).coordinate())
        }

        @objc private func pick(_ tap: UITapGestureRecognizer) {
            guard let view else { return }
            let point = tap.location(in: view)
            // Enlarge the hit area for tiny markers, ignoring satellites hidden behind the globe.
            var closest: (id: String, distance: CGFloat)?
            for (id, node) in satellites {
                let projected = view.projectPoint(node.position)
                let distance = hypot(CGFloat(projected.x) - point.x, CGFloat(projected.y) - point.y)
                guard distance < (closest?.distance ?? 24), (0...1).contains(projected.z) else { continue }
                let center = CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
                if view.hitTest(center, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node === node {
                    closest = (id, distance)
                }
            }
            if let closest { select?(closest.id) }
        }

        private func sphere(_ radius: Double, color: UIColor) -> SCNNode {
            let sphere = SCNSphere(radius: CGFloat(radius))
            sphere.segmentCount = radius > 1 ? 120 : 16
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = color
            sphere.materials = [material]
            return SCNNode(geometry: sphere)
        }

        /// Explicit UVs lock both bundled equirectangular layers to the geographic coordinate axes.
        private func mesh() -> SCNGeometry {
            var vertices: [SCNVector3] = [], uv: [CGPoint] = [], indices: [Int32] = []
            let n = 96, stride = Int32(2 * n + 1)
            for row in 0...n {
                for col in 0...(2 * n) {
                    let u = Double(col) / Double(2 * n), v = Double(row) / Double(n)
                    vertices.append(DutyGlobe.Point(latitude: 90 - 180 * v, longitude: 360 * u - 180).normal.scene)
                    uv.append(CGPoint(x: u, y: v))
                    if row < n, col < n * 2 {
                        let i = Int32(row) * stride + Int32(col)
                        indices += [i, i + stride, i + 1, i + 1, i + stride, i + stride + 1]
                    }
                }
            }
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: vertices),
                                                 SCNGeometrySource(textureCoordinates: uv)],
                                       elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
            let material = SCNMaterial()
            material.lightingModel = .lambert
            if let earth = UIImage(named: "DutyGlobe-earth") { material.diffuse.contents = earth }
            else { material.diffuse.contents = UIColor.systemBlue }
            material.diffuse.mipFilter = .linear
            material.emission.contents = UIImage(named: "DutyGlobe-towns")
            material.emission.intensity = 0.56
            material.emission.mipFilter = .linear
            geometry.materials = [material]
            return geometry
        }

        private func lines(_ paths: [[SCNVector3]], color: UIColor) -> SCNGeometry? {
            var vertices: [SCNVector3] = [], indices: [Int32] = []
            for path in paths where path.count > 1 {
                let offset = Int32(vertices.count)
                vertices.append(contentsOf: path)
                for i in 1..<path.count {
                    let end = Int32(i) + offset
                    indices += [end - 1, end]
                }
            }
            guard !indices.isEmpty else { return nil }
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)],
                                       elements: [SCNGeometryElement(indices: indices, primitiveType: .line)])
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = color
            geometry.materials = [material]
            return geometry
        }
    }
}
