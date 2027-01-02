import SwiftUI
import SceneKit
import Metal
import simd
import ImageIO

/// Decode the bundled PNGs directly at display resolution. Both original
/// images at full size cost 36 MiB before GPU texture and mipmap copies.
/// The day layer is shared across projections through a purgeable cache.
@MainActor
enum DutyGlobeTexture {
    static let constrained = ProcessInfo.processInfo.physicalMemory <= 4 * 1_073_741_824
    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 2
        cache.totalCostLimit = (constrained ? 14 : 28) * 1_048_576
        return cache
    }()

    static var daylight: Image {
        if let source = image() { return Image(uiImage:source) }
        return Image(systemName:"globe")
    }

    static func image(night: Bool = false) -> UIImage? {
        let name = night ? "DutyGlobe-towns" : "DutyGlobe-earth"
        if let cached = images.object(forKey:name as NSString) { return cached }
        let limit = night ? (constrained ? 1536 : 2048) : (constrained ? 2048 : 3072)
        guard let url = Bundle.main.url(forResource:name,withExtension:"png") ??
                Bundle.main.url(forResource:name,withExtension:"png",subdirectory:"DutyGlobe") else {
            return UIImage(named:name)
        }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:limit,
            kCGImageSourceShouldCacheImmediately:true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
              let pixels = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else {
            return UIImage(contentsOfFile:url.path)
        }
        let image = UIImage(cgImage:pixels)
        images.setObject(image,forKey:name as NSString,cost:pixels.bytesPerRow*pixels.height)
        return image
    }
}

struct DutyGlobeCanvas: View {
    let frame: DutyGlobeFrame
    @Binding var following: Bool
    let center: DutyGlobe.Point?
    let centerRevision: Int
    let select: (String) -> Void
    let pickGround: (DutyGlobe.Point) -> Void
    let seek: (Date) -> Void
    let releaseCamera: () -> Void
    let showPlaces: Bool
    let clouds: UIImage?
    var flat: Bool = false
    static let hasGPU = MTLCreateSystemDefaultDevice() != nil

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
                                  centerRevision: centerRevision, select: select, pickGround: pickGround,
                                  seek: seek, releaseCamera: releaseCamera, showPlaces: showPlaces, clouds: clouds)
            } else {
                DutyOrbitRendererFlat(snapshot: frame, following: $following, center: center,
                                      revision: centerRevision, select: select, pick: pickGround, seek: seek,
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
    func radius(_ enhanced: Bool) -> Double {
        let scale = altitude / DutyGlobe.radius
        return 1 + (enhanced ? min(0.32,max(0.06,scale)) : max(0,scale))
    }
    func vehicle(_ enhanced: Bool) -> SCNVector3 { (normal * radius(enhanced)).scene }
    var surface: SCNVector3 { (normal * 1.0005).scene }
}

/// Use screen-space markers rather than textured spheres, so satellites
/// maintain tap size and legibility while orbit geometry stays in model space.
@MainActor
private final class DutyOrbitTagLayer: UIView {
    var vehicles: [DutyGlobeFrame.Vehicle] = []
    var cluster: (([String]) -> Void)?
    var showNames = true
    var enhanced = true
    var toward = DutyGlobe.Vector(x: 0, y: 0, z: 1)
    var distance = 3.5
    weak var places: DutyPlaceLayer?
    private var targets: [DutyOrbitGlyph.Mark] = []

    override func draw(_ rect: CGRect) {
        guard let view = superview as? SCNView, view.scene != nil, view.pointOfView != nil,
              bounds.width > 0, bounds.height > 0 else { return }
        func project(_ point: DutyGlobe.Point) -> CGPoint? {
            // A visible satellite may be just beyond the ground horizon.
            // Cull only when the camera-to-spacecraft ray intersects Earth.
            let horizon = acos(1 / distance) + acos(1 / point.radius(enhanced))
            guard toward.dot(point.normal) >= cos(horizon) else { return nil }
            let p = view.projectPoint(point.vehicle(enhanced))
            guard p.x.isFinite, p.y.isFinite, (0...1).contains(p.z) else { return nil }
            return CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
        }
        var marks: [DutyOrbitGlyph.Mark] = []
        for vehicle in vehicles {
            guard let center = project(vehicle.point), bounds.contains(center) else { continue }
            let next = vehicle.forward.flatMap(project)
            if vehicle.palette == 0, enhanced, distance <= 1.80, distance > 1.001 {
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

    func openCluster(_ id: String) -> Bool {
        guard let cluster, let mark = targets.first(where:{ $0.vehicle.id == id }), !mark.neighbours.isEmpty else { return false }
        cluster([id] + mark.neighbours)
        return true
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
    let seek: (Date) -> Void
    let releaseCamera: () -> Void
    let showPlaces: Bool
    let clouds: UIImage?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = DutyGlobeTexture.constrained ? .none : .multisampling2X
        view.rendersContinuously = false
        view.isPlaying = false
        let renderer = Renderer()
        context.coordinator.renderer = renderer
        renderer.attach(to:view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        guard let renderer = context.coordinator.renderer else { return }
        renderer.stopFollowing = { [binding = _following, releaseCamera] in
            if binding.wrappedValue { binding.wrappedValue = false }
            releaseCamera()
        }
        renderer.seek = seek
        renderer.select = select
        renderer.pickGround = pickGround
        renderer.update(self)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.renderer?.detach(from:view)
        coordinator.renderer = nil
    }

    /// SwiftUI may keep the coordinator alive until after the transition to
    /// MapKit. Release its scene, paths and texture references at dismantle.
    @MainActor
    final class Coordinator {
        var renderer: Renderer?
    }

    @MainActor
    final class Renderer: NSObject {
        private let scene = SCNScene()
        private let camera = SCNNode()
        private let sun = SCNNode()
        private let weather = SCNNode()
        private let labels = DutyPlaceLayer()
        private var lastImage: UIImage?
        private var placeNames = true
        private weak var view: SCNView?
        private var gestures: [UIGestureRecognizer] = []
        private var latitude = 32.0
        private var longitude = 111.0
        private var distance = 3.5
        private var centerRevision = -1
        private let tags = DutyOrbitTagLayer()
        private let model = SCNNode()
        private let aperture = SCNNode()
        private var followFloor = 1.1
        private var sites: [String: SCNNode] = [:]
        private let orbit = SCNNode(), trace = SCNNode(), beams = SCNNode(), rings = SCNNode()
        private var paths = DutyOrbitStrokes()
        private var bands: [Int: SCNNode] = [:]
        private var overlayKey: DutyGlobeFrame.OverlayKey?
        private var overlays: [DutyOrbitLine: SCNNode] = [:]
        private let surveyNodes = SCNNode()
        private let imagingRay = SCNNode()
        private let payloadShell = SCNNode(), payloadOutline = SCNNode()
        private var sensorRight: SIMD3<Float>?
        private var flight: SIMD3<Float>?
        private var perspective = DutyOrbitLayers.Camera.free
        private var focus: DutyGlobeFrame.Vehicle?
        private var measuring = false
        private var enhanced = true
        private var observer: DutyGlobe.Point?
        private let glowLayer = SCNNode()
        private let night = SCNNode()
        private var nightSun: DutyGlobe.Vector?
        private var nightPoints = [SCNVector3]()
        private var nightSources = [SCNGeometrySource]()
        private var nightFaces: SCNGeometryElement?
        private var eyeRange = 3.5
        private var lineOfSight = false
        var seek: ((Date) -> Void)?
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
                glowLayer.addChildNode(glow)
            }
            root.addChildNode(glowLayer)
            root.addChildNode(night)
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
            for node in [orbit, trace, beams, rings, surveyNodes, imagingRay, payloadOutline, payloadShell] {
                root.addChildNode(node)
            }
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 44
            camera.camera?.zNear = 0.001
            camera.camera?.zFar = 16
            root.addChildNode(camera)
            view.scene = scene
            view.pointOfView = camera
            let pan = UIPanGestureRecognizer(target: self, action: #selector(rotate(_:)))
            pan.maximumNumberOfTouches = 1
            gestures = [pan, UILongPressGestureRecognizer(target:self,action:#selector(pin(_:))),
                        UIPinchGestureRecognizer(target:self,action:#selector(zoom(_:))),
                        UITapGestureRecognizer(target:self,action:#selector(pick(_:)))]
            for gesture in gestures { view.addGestureRecognizer(gesture) }
            moveCamera()
        }

        func detach(from view: SCNView) {
            guard self.view === view else { return }
            stopFollowing = nil
            tags.cluster = nil
            select = nil
            seek = nil
            pickGround = nil
            for gesture in gestures {
                gesture.removeTarget(self,action:nil)
                view.removeGestureRecognizer(gesture)
            }
            gestures.removeAll()
            tags.removeFromSuperview()
            labels.removeFromSuperview()
            view.rendersContinuously = false
            view.isPlaying = false
            view.pointOfView = nil
            view.scene = nil
            self.view = nil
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
            let scaleChanged = enhanced != frame.layers.enhanced
            enhanced = frame.layers.enhanced
            tags.enhanced = enhanced
            perspective = frame.layers.camera
            let followsAxis = perspective == .sensor || perspective == .payload
            observer = followsAxis ? frame.payloadAim : frame.targetPoint
            lineOfSight = followsAxis ? frame.payloadAim != nil : frame.visibleFromTarget
            eyeRange = max(3.5, (frame.vehicles.map { $0.point.radius(enhanced) }.max() ?? 1) * 3.1)
            camera.camera?.zFar = max(16,eyeRange * 2, (frame.focus?.radius(false) ?? 1) * 2)
            camera.camera?.projectionDirection = .vertical
            let bounds = view?.bounds.size ?? .zero
            let aspect = bounds.height > 0 ? Double(bounds.width/bounds.height) : 1
            camera.camera?.fieldOfView = CGFloat(frame.verticalAngle(aspect:aspect))
            cityLights(frame)
            measuring = frame.survey.active
            focus = frame.vehicles.first { $0.palette == 0 }
            weather.geometry?.firstMaterial?.transparency = CGFloat(frame.layers.opacity)
            trace.isHidden = !frame.layers.ground
            beams.isHidden = !frame.layers.links || followsAxis || perspective == .nadir
            rings.isHidden = !frame.layers.links
            updateOverlays(frame)
            if renderer.clouds !== lastImage {
                lastImage = renderer.clouds
                weather.geometry?.firstMaterial?.diffuse.contents = lastImage
                weather.isHidden = lastImage == nil
            }
            sun.position = (frame.sunlight.normal * 4).scene
            sun.look(at: SCNVector3Zero)
            if renderer.centerRevision != centerRevision {
                centerRevision = renderer.centerRevision
                distance = perspective == .site ? 1.36 : 3.5
                if perspective == .constellation { distance = eyeRange }
                latitude = renderer.center?.latitude ?? 32
                longitude = renderer.center?.longitude ?? 111
            }
            if perspective == .constellation {
                distance = eyeRange
            } else if scaleChanged {
                distance = 3.5
            }
            followFloor = 1.1
            if renderer.following, let point = frame.focus {
                followFloor = point.radius(enhanced) + 0.16
                distance = max(followFloor, distance)
                latitude = point.latitude
                longitude = point.longitude
            }
            tags.vehicles = perspective == .nadir || (perspective == .sensor && lineOfSight) ? frame.vehicles.filter { $0.palette != 0 } : frame.vehicles
            tags.cluster = frame.cluster
            tags.showNames = frame.labels
            if let vehicle = focus {
                model.position = vehicle.point.vehicle(enhanced)
                if let future = vehicle.forward {
                    let next = future.vehicle(enhanced)
                    let delta = simd_float3(next.x, next.y, next.z) - model.simdPosition
                    if simd_length_squared(simd_cross(delta, model.simdPosition)) > 1e-12 {
                        model.look(at: next, up: vehicle.point.normal.scene, localFront: SCNVector3(0, 0, 1))
                    }
                }
                aperture.simdOrientation = simd_quatf(angle:0,axis:SIMD3(1,0,0))
                if let aim = frame.projection?.center, frame.layers.showImaging {
                    // Only articulate the illustrative optics. Sensor data
                    // does not establish spacecraft body orientation.
                    let local = model.convertPosition(aim.surface,from:nil)
                    let ray = SIMD3(local.x,local.y,local.z)
                    if simd_length_squared(ray) > 1e-12 {
                        aperture.simdOrientation = simd_quatf(from:SIMD3(0,-1,0),to:simd_normalize(ray))
                    }
                }
            }
            var connections: [[SCNVector3]] = []
            let contacts = frame.contacts.filter { frame.shows($0) }
            let names = contacts.map(\.id)
            if lastSites != names || lastMask != frame.minimum {
                lastSites = names
                lastMask = frame.minimum
                footprint = nil
            }
            let active = Set(names)
            for id in sites.keys.filter({ !active.contains($0) }) { sites.removeValue(forKey: id)?.removeFromParentNode() }
            for site in contacts {
                let node = sites[site.id] ?? sphere(0.019, color: .white)
                if node.parent == nil { scene.rootNode.addChildNode(node) }
                sites[site.id] = node
                node.position = site.station.point.surface
                let p = site.station.point
                let selected = frame.targetPoint?.latitude == p.latitude && frame.targetPoint?.longitude == p.longitude
                node.geometry?.firstMaterial?.diffuse.contents = selected ? UIColor.systemOrange : site.visible ? contact : UIColor.white
                if site.visible, let focus = frame.focus { connections.append([node.position, focus.vehicle(enhanced)]) }
            }
            if let focus = frame.focus {
                connections.append([focus.vehicle(enhanced), focus.surface])
                let angle = focus.footprintAngle(minimumElevation: frame.minimum)
                if abs((footprint ?? -1) - angle) > 0.0003 {
                    footprint = angle
                    let circles = contacts.map { item in
                        item.station.point.circle(angle: angle).map { ($0 * 1.005).scene }
                    }
                    rings.geometry = lines(circles, color: contact.withAlphaComponent(0.8))
                }
            } else {
                footprint = nil
                rings.geometry = nil
            }
            beams.geometry = lines(connections, color: contact)
            if paths.update(frame) || scaleChanged { refreshPaths() }
            moveCamera()
        }

        private func updatePayload(_ frame: DutyGlobeFrame) {
            sensorRight = nil
            flight = nil
            imagingRay.geometry = nil
            payloadShell.geometry = nil
            payloadOutline.geometry = nil
            guard let view = frame.projection, let center = view.center, let focus = frame.focus else { return }
            let forward = view.requirement.basis.forward
            flight = SIMD3(Float(forward.y),Float(forward.z),Float(forward.x))
            let rim = view.path.map(\.surface)
            if view.hasFrame, view.source != .vector {
                let left = view.line ? rim[0] : rim[(rim.count-1)/2]
                let right = view.line ? rim[rim.count-1] : rim[0]
                sensorRight = SIMD3(right.x-left.x,right.y-left.y,right.z-left.z)
            }
            guard frame.layers.showImaging else { return }
            let color = frame.payloadTint
            payloadOutline.geometry = lines([frame.payloadPath.map(\.surface)],color:color)
            guard perspective != .sensor, perspective != .observer, perspective != .nadir else { return }
            let apex = focus.vehicle(enhanced)
            var rays = [[apex,center.surface]]
            if rim.count >= 2 {
                // Only consecutive samples form faces. The line detector
                // remains an open fan, never a synthetic rectangular cone.
                var triangles = [Int32]()
                for i in 1..<rim.count {
                    triangles.append(contentsOf:[0,Int32(i),Int32(i+1)])
                }
                let mesh = SCNGeometry(sources:[SCNGeometrySource(vertices:[apex]+rim)],
                                       elements:[SCNGeometryElement(indices:triangles,primitiveType:.triangles)])
                let tint = SCNMaterial()
                tint.lightingModel = .constant
                tint.diffuse.contents = color.withAlphaComponent(view.line ? 0.26 : 0.13)
                tint.isDoubleSided = true
                tint.writesToDepthBuffer = false
                mesh.materials = [tint]
                payloadShell.geometry = mesh
                let count = view.line ? 1 : 4
                for i in 0..<(view.line ? 2 : 4) {
                    rays.append([apex,rim[i*(rim.count-1)/count]])
                }
            }
            imagingRay.geometry = lines(rays,color:color.withAlphaComponent(0.8))
        }

        private func updateOverlays(_ frame: DutyGlobeFrame) {
            updatePayload(frame)
            guard overlayKey != frame.overlayKey else { return }
            overlayKey = frame.overlayKey
            let ground = frame.groundLines
            for (kind, node) in overlays where ground[kind] == nil { node.geometry = nil }
            for (kind, paths) in ground {
                let node = overlays[kind] ?? SCNNode()
                if node.parent == nil { scene.rootNode.addChildNode(node); overlays[kind] = node }
                node.geometry = lines(paths.map { $0.map(\.surface) }, color: kind.color)
            }
            for node in surveyNodes.childNodes { node.removeFromParentNode() }
            for point in frame.survey.points {
                let pin = sphere(0.012, color: DutyOrbitLine.measure.color)
                pin.position = point.surface
                surveyNodes.addChildNode(pin)
            }
        }

        private func refreshPaths() {
            var grouped: [Int: [[SCNVector3]]] = [:]
            var surface: [[SCNVector3]] = []
            for stroke in paths.strokes {
                let key = stroke.palette * 2 + (stroke.past ? 1 : 0)
                grouped[key, default: []].append(stroke.points.map { $0.point.vehicle(enhanced) })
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
                node.geometry = lines(segments, color: color.withAlphaComponent(key < 2 ? (past ? 0.63 : 1) : (past ? 0.24 : 0.46)), dashed: past)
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
            let housing = SCNCylinder(radius:0.0053,height:0.006)
            housing.firstMaterial?.diffuse.contents = UIColor.darkGray
            let barrel = SCNNode(geometry:housing)
            barrel.position = SCNVector3(0,-0.009,0)
            model.addChildNode(aperture)
            aperture.addChildNode(barrel)
            let lens = sphere(0.0045, color: DutyOrbitGlyph.color(0))
            lens.position = SCNVector3(0,-0.01,0)
            aperture.addChildNode(lens)
            model.isHidden = true
        }

        /// Orient a chase camera using the local tangent of the actual
        /// ground track. A missing sample must not fabricate a heading.
        private func placeChaseCamera() -> DutyGlobe.Point? {
            guard perspective == .chase, let focus, let next = focus.forward else { return nil }
            let radial = focus.point.normal
            let tangent = next.normal + radial * (-next.normal.dot(radial))
            let speed = sqrt(tangent.dot(tangent))
            guard speed > 1e-9 else { return nil }
            let eye = radial * (focus.point.radius(enhanced) + 0.19) + tangent * (-0.38/speed)
            camera.position = eye.scene
            camera.look(at: focus.point.vehicle(enhanced), up: radial.scene, localFront: SCNVector3(0, 0, -1))
            distance = sqrt(eye.dot(eye))
            return eye.coordinate()
        }

        private func placeTargetCamera() -> DutyGlobe.Point? {
            guard let observer, let focus, lineOfSight,
                  perspective == .sensor || perspective == .observer else { return nil }
            let viewFromSpace = perspective == .sensor
            let eye = viewFromSpace ? focus.point : observer
            let target = viewFromSpace ? observer.surface : focus.point.vehicle(enhanced)
            distance = viewFromSpace ? max(1.001,eye.radius(false)) : 1.0006
            camera.position = (eye.normal * distance).scene
            let gaze = simd_float3(target.x,target.y,target.z) - camera.simdPosition
            var up = viewFromSpace ? SIMD3<Float>(0,1,0) : camera.simdPosition
            if viewFromSpace, let sensorRight {
                let top = simd_cross(sensorRight,gaze)
                if simd_length_squared(top) > 1e-20 { up = simd_normalize(top) }
            }
            if simd_length_squared(simd_cross(gaze,up)) < 1e-11 {
                up = abs(gaze.y) > 0.85 * simd_length(gaze) ? [0,0,1] : [0,1,0]
            }
            camera.look(at:target, up:SCNVector3(up.x,up.y,up.z), localFront:SCNVector3(0,0,-1))
            return eye
        }

        /// Frame the satellite and the aim point together, from behind the
        /// orbital tangent. Looking along-track exposes left/right slews.
        private func placePayloadCamera() -> DutyGlobe.Point? {
            guard perspective == .payload, let focus, let observer, let flight, lineOfSight else { return nil }
            let p = focus.point.vehicle(enhanced), q = observer.surface
            let satellite = SIMD3(p.x,p.y,p.z), strike = SIMD3(q.x,q.y,q.z)
            let middle = (satellite+strike)/2
            let normal = simd_normalize(middle)
            let scale = max(0.08,simd_distance(satellite,strike))
            let eye = middle + scale*(normal*0.68 - flight*2.1)
            camera.simdPosition = eye
            camera.look(at: SCNVector3(middle.x,middle.y,middle.z),
                        up:SCNVector3(normal.x,normal.y,normal.z),localFront:SCNVector3(0,0,-1))
            distance = Double(simd_length(eye))
            return DutyGlobe.Vector(x:Double(eye.x),y:Double(eye.y),z:Double(eye.z)).coordinate()
        }

        private func moveCamera() {
            latitude = min(89.9, max(-89.9, latitude))
            var point = DutyGlobe.Point(latitude: latitude, longitude: longitude)
            let telescope = perspective == .sensor || perspective == .observer
            if let eye = placeTargetCamera() ?? placePayloadCamera() ?? placeChaseCamera() {
                point = eye
            } else {
                if telescope || perspective == .payload || (perspective == .chase && focus?.forward == nil) {
                    distance = 3.5
                }
                if perspective == .nadir, let focus {
                    point = focus.point
                    distance = max(1.001,point.radius(false))
                }
                camera.position = (point.normal * distance).scene
                let north = DutyGlobe.Vector(x: 0, y: 1, z: 0)
                let up = abs(point.latitude) > 89.99 ? DutyGlobe.Vector(x: 0, y: 0, z: 1) : north
                camera.look(at: SCNVector3Zero, up: up.scene, localFront: SCNVector3(0, 0, -1))
            }
            let inside = perspective == .observer && lineOfSight
            glowLayer.isHidden = inside
            beams.isHidden = inside || beams.isHidden
            orbit.isHidden = (perspective == .sensor && lineOfSight) || perspective == .nadir
            imagingRay.isHidden = telescope || perspective == .nadir
            tags.toward = point.normal
            tags.distance = distance
            tags.setNeedsDisplay()
            var factor = Float(min(1.6, max(0.02, (distance - 1) / 2.5)))
            if perspective == .sensor && lineOfSight {
                factor *= Float(min(1,(camera.camera?.fieldOfView ?? 44)/44))
            }
            let scale = SCNVector3(factor, factor, factor)
            for site in sites.values { site.scale = scale }
            for pin in surveyNodes.childNodes { pin.scale = scale }
            model.isHidden = !enhanced || telescope || distance > 1.80 || perspective == .nadir || focus == nil || focus?.forward == nil
            labels.display(toward: point.normal, distance: distance, enabled: placeNames && !inside)
            if telescope { labels.setNeedsLayout() }
            view?.setNeedsDisplay()
        }

        private func detachCamera() {
            if perspective != .free {
                perspective = .free
                distance = max(distance, 1.36)
            }
            stopFollowing?()
        }

        @objc private func rotate(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began { detachCamera() }
            let delta = pan.translation(in: view)
            pan.setTranslation(.zero, in: view)
            longitude -= Double(delta.x) * 0.16 * (distance - 1)
            latitude += Double(delta.y) * 0.16 * (distance - 1)
            moveCamera()
        }

        @objc private func zoom(_ pinch: UIPinchGestureRecognizer) {
            if pinch.state == .began && perspective != .free { detachCamera() }
            distance = min(max(6, eyeRange), max(followFloor, 1 + (distance - 1) / max(0.1, Double(pinch.scale))))
            pinch.scale = 1
            moveCamera()
        }

        @objc private func pin(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let view else { return }
            // Intersect the mathematical display sphere rather than a triangle
            // of the lower-resolution texture mesh, even under the cloud shell.
            let tap = press.location(in: view)
            let far = view.unprojectPoint(SCNVector3(Float(tap.x), Float(tap.y), 1))
            let eye = camera.position
            let origin = DutyGlobe.Vector(x: Double(eye.x), y: Double(eye.y), z: Double(eye.z))
            let ray = DutyGlobe.Vector(x: Double(far.x), y: Double(far.y), z: Double(far.z)) + origin * -1
            let a = ray.dot(ray), b = ray.dot(origin)
            let discriminant = b*b - a * (origin.dot(origin) - 1)
            guard a.isFinite, a > 0, b < 0, discriminant >= 0 else { return }
            let point = origin + ray * ((-b - sqrt(discriminant)) / a)
            pickGround?(point.coordinate())
        }

        @objc private func pick(_ tap: UITapGestureRecognizer) {
            guard let view else { return }
            let point = tap.location(in: view)
            guard !measuring else { return }
            if let id = tags.pick(at: point) {
                if !tags.openCluster(id) { select?(id) }
                return
            }
            let hit = paths.hit(point) { [self] sample in
                let horizon = acos(1 / distance) + acos(1 / sample.radius(enhanced))
                guard tags.toward.dot(sample.normal) > cos(horizon) else { return nil }
                let projected = view.projectPoint(sample.vehicle(enhanced))
                guard (0...1).contains(projected.z), projected.x.isFinite, projected.y.isFinite else { return nil }
                return CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
            }
            if let hit {
                if hit.id != focus?.id { select?(hit.id) }
                seek?(hit.date)
            }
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
            if let earth = DutyGlobeTexture.image() { material.diffuse.contents = earth }
            else { material.diffuse.contents = UIColor.systemBlue }
            material.diffuse.mipFilter = .linear
            nightPoints = vertices
            nightSources = [SCNGeometrySource(vertices:vertices),SCNGeometrySource(textureCoordinates:uv)]
            nightFaces = geometry.elements.first
            geometry.materials = [material]
            return geometry
        }

        // Tint the bundled static lights by solar incidence. Rebuild only
        // the small vertex-colour buffer when the terminator moves ~1°.
        private func cityLights(_ frame: DutyGlobeFrame) {
            night.isHidden = !frame.layers.lights
            guard frame.layers.lights, let faces = nightFaces else { return }
            let sun = frame.sunlight.normal
            if let last = nightSun, last.dot(sun) > 0.99985 { return }
            guard let image = DutyGlobeTexture.image(night:true) else { return }
            nightSun = sun
            let direction = SIMD3<Float>(Float(sun.x),Float(sun.y),Float(sun.z))
            let colors = nightPoints.map { point -> SIMD4<Float> in
                let incidence = simd_dot(SIMD3(point.x,point.y,point.z),direction)
                let light = max(0,min(0.68,-incidence * 5))
                return SIMD4(light,light,light,1)
            }
            let source = SCNGeometrySource(data:colors.withUnsafeBytes { Data($0) }, semantic:.color,
                                            vectorCount:colors.count, usesFloatComponents:true,
                                            componentsPerVector:4, bytesPerComponent:4, dataOffset:0,
                                            dataStride:MemoryLayout<SIMD4<Float>>.stride)
            let mesh = SCNGeometry(sources:nightSources + [source],elements:[faces])
            let material = SCNMaterial()
            material.diffuse.contents = image
            material.diffuse.mipFilter = .linear
            material.lightingModel = .constant
            material.blendMode = .add
            material.writesToDepthBuffer = false
            mesh.materials = [material]
            night.geometry = mesh
            night.scale = SCNVector3(1.00025,1.00025,1.00025)
            night.renderingOrder = 1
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
