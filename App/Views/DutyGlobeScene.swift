import SwiftUI
import SceneKit
import Metal
import simd

struct DutyGlobeCanvas: View {
    let frame: DutyGlobeFrame
    @Binding var following: Bool
    let center: DutyGlobe.Point?
    let centerRevision: Int
    let select: (String) -> Void
    let pickGround: (DutyGlobe.Point) -> Void
    let showPlaces: Bool
    let clouds: UIImage?
    var flat: Bool = false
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
            if Self.hasGPU && !flat {
                DutyGlobeRenderer(frame: frame, following: $following, center: center,
                                  centerRevision: centerRevision, select: select, pickGround: pickGround, showPlaces: showPlaces, clouds: clouds)
            } else {
                DutyOrbitRendererFlat(snapshot: frame, following: $following, center: center,
                                      revision: centerRevision, select: select, pick: pickGround,
                                      places: showPlaces, clouds: clouds)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.hasGPU && !flat ? "三维地球" : "平面地球")
        .accessibilityValue("显示 \(frame.vehicles.count) 颗卫星，轨迹" + (frame.trails ? "已开启" : "已隐藏"))
        .accessibilityHint("下方可选择卫星、时间和站点")
        .accessibilityIdentifier(Self.hasGPU && !flat ? "duty.globe.earth.canvas" : "duty.globe.flat.canvas")
    }
}

private extension DutyGlobe.Vector {
    var scene: SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }
}

private extension DutyGlobe.Point {
    // Keep low orbits legible and high orbits within the initial camera's field of view.
    var vehicleRadius: Double { 1 + min(0.32, max(0.06, altitude / DutyGlobe.radius)) }
    var vehicle: SCNVector3 { (normal * vehicleRadius).scene }
    var surface: SCNVector3 { (normal * 1.006).scene }
}

/// Use screen-space markers rather than textured spheres, so satellites
/// maintain tap size and legibility while orbit geometry stays in model space.
@MainActor
private final class DutyOrbitTagLayer: UIView {
    var vehicles: [DutyGlobeFrame.Vehicle] = []
    var showNames = true
    var toward = DutyGlobe.Vector(x: 0, y: 0, z: 1)
    var distance = 3.5
    weak var places: DutyPlaceLayer?
    private var targets: [DutyOrbitGlyph.Mark] = []

    override func draw(_ rect: CGRect) {
        guard let view = superview as? SCNView else { return }
        func project(_ point: DutyGlobe.Point) -> CGPoint? {
            // A visible satellite may be just beyond the ground horizon.
            // Cull only when the camera-to-spacecraft ray intersects Earth.
            let horizon = acos(1 / distance) + acos(1 / point.vehicleRadius)
            guard toward.dot(point.normal) >= cos(horizon) else { return nil }
            let p = view.projectPoint(point.vehicle)
            guard p.x.isFinite, p.y.isFinite, (0...1).contains(p.z) else { return nil }
            return CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
        }
        var marks: [DutyOrbitGlyph.Mark] = []
        for vehicle in vehicles {
            guard let center = project(vehicle.point), bounds.contains(center) else { continue }
            let next = vehicle.forward.flatMap(project)
            if vehicle.palette == 0, distance <= 1.80 {
                // Leave the zoomed-in model visible below its callout.
                let offset: CGFloat = center.y >= 78 ? -52 : 52
                let callout = CGPoint(x: center.x, y: center.y + offset)
                let leader = UIBezierPath()
                leader.move(to: center)
                leader.addLine(to: callout)
                DutyOrbitGlyph.color(0).withAlphaComponent(0.8).setStroke()
                leader.stroke()
                marks.append(.init(vehicle: vehicle, point: callout,
                                   next: next.map { CGPoint(x: $0.x, y: $0.y + offset) }))
            } else {
                marks.append(.init(vehicle: vehicle, point: center, next: next))
            }
        }
        let reserved: [CGRect] = places?.isHidden == false
            ? places?.subviews.filter { !$0.isHidden }.map { $0.frame } ?? [] : []
        targets = DutyOrbitGlyph.draw(marks, in: bounds, labels: showNames, excluding: reserved)
    }

    func pick(at point: CGPoint) -> String? {
        var closest: (id: String, distance: CGFloat)?
        for target in targets {
            let radius = hypot(target.point.x - point.x, target.point.y - point.y)
            if radius < (closest?.distance ?? 24) { closest = (target.vehicle.id, radius) }
        }
        return closest?.id
    }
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
        private let tags = DutyOrbitTagLayer()
        private let model = SCNNode()
        private var followFloor = 1.1
        private var sites: [String: SCNNode] = [:]
        private let orbit = SCNNode(), trace = SCNNode(), beams = SCNNode(), rings = SCNNode()
        private var paths = DutyOrbitStrokes()
        private var bands: [Int: SCNNode] = [:]
        private var footprint: Double?
        private var lastSites: [String] = []
        private var lastMask: Double?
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
            tags.places = labels
            tags.frame = view.bounds
            tags.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            tags.contentMode = .redraw
            tags.backgroundColor = .clear
            tags.isOpaque = false
            tags.isUserInteractionEnabled = false
            view.addSubview(tags)
            installSatelliteModel()
            root.addChildNode(model)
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
            followFloor = 1.1
            if renderer.following, let point = frame.focus {
                followFloor = point.vehicleRadius + 0.16
                distance = max(followFloor, distance)
                latitude = point.latitude
                longitude = point.longitude
            }
            tags.vehicles = frame.vehicles
            tags.showNames = frame.labels
            if let vehicle = frame.vehicles.first(where: { $0.palette == 0 }) {
                model.position = vehicle.point.vehicle
                if let future = vehicle.forward {
                    let next = future.vehicle
                    let delta = simd_float3(next.x, next.y, next.z) - model.simdPosition
                    if simd_length_squared(simd_cross(delta, model.simdPosition)) > 1e-12 {
                        model.look(at: next, up: vehicle.point.normal.scene, localFront: SCNVector3(0, 0, 1))
                    }
                }
            }
            moveCamera()
            var connections: [[SCNVector3]] = []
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
            if paths.update(frame) { refreshPaths() }
        }

        private func refreshPaths() {
            var grouped: [Int: [[SCNVector3]]] = [:]
            var surface: [[SCNVector3]] = []
            for stroke in paths.strokes {
                let key = stroke.palette * 2 + (stroke.past ? 1 : 0)
                grouped[key, default: []].append(stroke.points.map { $0.point.vehicle })
                if stroke.palette == 0 { surface.append(stroke.points.map { $0.point.surface }) }
            }
            trace.geometry = lines(surface, color: sea.withAlphaComponent(0.70))
            for (key, node) in bands where grouped[key] == nil { node.geometry = nil }
            // Batch by tint and time direction instead of one draw call per track.
            for (key, segments) in grouped {
                let past = !key.isMultiple(of: 2)
                let color = DutyOrbitGlyph.color(key / 2)
                let node = bands[key] ?? SCNNode()
                if node.parent == nil { orbit.addChildNode(node); bands[key] = node }
                node.geometry = lines(segments, color: color.withAlphaComponent(past ? 0.58 : 1), dashed: past)
            }
        }

        /// Illustrative body, panel wings and aperture, oriented along track.
        /// These dimensions and directions do not represent measured attitude.
        private func installSatelliteModel() {
            func piece(_ width: CGFloat, _ height: CGFloat, _ length: CGFloat, at x: Float, color: UIColor) {
                let box = SCNBox(width: width, height: height, length: length, chamferRadius: 0.00035)
                let material = SCNMaterial()
                material.lightingModel = .blinn
                material.diffuse.contents = color
                material.emission.contents = color
                material.emission.intensity = 0.45
                box.materials = [material]
                let part = SCNNode(geometry: box)
                part.position = SCNVector3(x, 0, 0)
                model.addChildNode(part)
            }
            piece(0.017, 0.014, 0.023, at: 0, color: .init(white: 0.93, alpha: 1))
            piece(0.029, 0.003, 0.003, at: 0, color: DutyOrbitGlyph.color(0))
            for sign: Float in [-1, 1] {
                for index in 0..<3 {
                    let x = sign * (0.017 + Float(index) * 0.010)
                    piece(0.009, 0.002, 0.018, at: x, color: .init(red: 0.13, green: 0.36, blue: 0.85, alpha: 1))
                }
            }
            let lens = sphere(0.005, color: DutyOrbitGlyph.color(0))
            lens.position = SCNVector3(0, 0, 0.012)
            model.addChildNode(lens)
            model.isHidden = true
        }

        private func moveCamera() {
            latitude = min(89.9, max(-89.9, latitude))
            let point = DutyGlobe.Point(latitude: latitude, longitude: longitude)
            camera.position = (point.normal * distance).scene
            camera.look(at: SCNVector3Zero)
            tags.toward = point.normal
            tags.distance = distance
            tags.setNeedsDisplay()
            model.isHidden = distance > 1.80 || !tags.vehicles.contains(where: { $0.palette == 0 })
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
            distance = min(6, max(followFloor, 1 + (distance - 1) / max(0.1, Double(pinch.scale))))
            pinch.scale = 1
            moveCamera()
        }

        @objc private func pin(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let view else { return }
            let hits = view.hitTest(press.location(in: view), options: [
                .searchMode: SCNHitTestSearchMode.all.rawValue, .backFaceCulling: true
            ])
            guard let hit = hits.first(where: { $0.node.name == "surface" }) else { return }
            let p = hit.worldCoordinates
            pickGround?(DutyGlobe.Vector(x: Double(p.x), y: Double(p.y), z: Double(p.z)).coordinate())
        }

        @objc private func pick(_ tap: UITapGestureRecognizer) {
            guard let view else { return }
            let point = tap.location(in: view)
            if let id = tags.pick(at: point) { select?(id) }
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

        private func lines(_ paths: [[SCNVector3]], color: UIColor, dashed: Bool = false) -> SCNGeometry? {
            var vertices: [SCNVector3] = [], indices: [Int32] = []
            for path in paths where path.count > 1 {
                let offset = Int32(vertices.count)
                vertices.append(contentsOf: path)
                for i in 1..<path.count {
                    if dashed && i.isMultiple(of: 3) { continue }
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
