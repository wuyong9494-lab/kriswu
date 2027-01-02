import SwiftUI
import UIKit

/// CPU-only world view. The bundled equirectangular texture and weather
/// observation share a projection. Panning and picking generate no requests.
@MainActor
struct DutyOrbitRendererFlat: UIViewRepresentable {
    let snapshot: DutyGlobeFrame
    @Binding var following: Bool
    let center: DutyGlobe.Point?
    let revision: Int
    let select: (String) -> Void
    let pick: (DutyGlobe.Point) -> Void
    let seek: (Date) -> Void
    let places: Bool
    let clouds: UIImage?

    func makeUIView(context: Context) -> World { World(frame: .zero) }
    func updateUIView(_ view: World, context: Context) { view.update(self) }
    static func dismantleUIView(_ view: World, coordinator: ()) { view.detach() }

    final class World: UIView {
        private var source: DutyOrbitRendererFlat?
        private var latitude = 0.0
        private var longitude = 0.0
        private var scale: CGFloat = 1
        private var paths = DutyOrbitStrokes()
        private var groundLines = [DutyOrbitLine: [[DutyGlobe.Point]]]()
        private var earth = DutyGlobeTexture.image()
        private var gestures: [UIGestureRecognizer] = []
        private var displayed: [DutyOrbitGlyph.Mark] = []

        private var worldWidth: CGFloat {
            max(bounds.width, min(bounds.height * 2, bounds.width * 1.8) * scale, bounds.width * scale)
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isOpaque = false
            contentMode = .redraw
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panWorld(_:)))
            pan.maximumNumberOfTouches = 1
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapWorld(_:)))
            let pin = UILongPressGestureRecognizer(target: self, action: #selector(holdWorld(_:)))
            let zoom = UIPinchGestureRecognizer(target: self, action: #selector(zoomWorld(_:)))
            tap.require(toFail: pin)
            gestures = [pan, tap, pin, zoom]
            for gesture in gestures { addGestureRecognizer(gesture) }
        }
        required init?(coder: NSCoder) { nil }

        func detach() {
            source = nil
            for gesture in gestures {
                gesture.removeTarget(self,action:nil)
                removeGestureRecognizer(gesture)
            }
            gestures.removeAll()
            displayed.removeAll()
            groundLines.removeAll()
            paths = DutyOrbitStrokes()
            earth = nil
        }

        func update(_ next: DutyOrbitRendererFlat) {
            if next.revision != source?.revision {
                let point = next.center ?? next.snapshot.focus
                latitude = point?.latitude ?? 0
                longitude = point?.longitude ?? 0
            }
            if next.following, let focus = next.snapshot.focus {
                longitude = focus.longitude
                latitude = focus.latitude
            }
            if next.snapshot.overlayKey != source?.snapshot.overlayKey {
                groundLines = next.snapshot.groundLines
            }
            source = next
            paths.update(next.snapshot)
            adjust()
        }

        private func adjust() {
            guard worldWidth > 0 else { return }
            let limit = max(0, 90 - 180 * Double(bounds.height / worldWidth))
            latitude = min(limit, max(-limit, latitude))
            longitude = longitude.remainder(dividingBy: 360)
            setNeedsDisplay()
        }

        override func layoutSubviews() { super.layoutSubviews(); adjust() }

        private func project(_ point: DutyGlobe.Point) -> CGPoint {
            let dx = (point.longitude - longitude).remainder(dividingBy: 360)
            return CGPoint(x: bounds.midX + CGFloat(dx / 360) * worldWidth,
                           y: bounds.midY + CGFloat((latitude - point.latitude) / 360) * worldWidth)
        }

        private func ground(_ p: CGPoint) -> DutyGlobe.Point? {
            guard worldWidth > 0, worldWidth.isFinite, p.x.isFinite, p.y.isFinite else { return nil }
            let lon = longitude + Double((p.x - bounds.midX) / worldWidth) * 360
            let lat = latitude - Double((p.y - bounds.midY) / worldWidth) * 360
            guard (-90...90).contains(lat) else { return nil }
            return DutyGlobe.Point(latitude: lat, longitude: lon.remainder(dividingBy: 360))
        }

        override func draw(_ rect: CGRect) {
            guard let source, worldWidth > 0, worldWidth.isFinite, bounds.height.isFinite else { return }
            let x = bounds.midX - worldWidth * CGFloat((longitude + 180) / 360)
            let y = bounds.midY - worldWidth * CGFloat((90 - latitude) / 360)
            // Duplicate only the sections needed at the dateline.
            for offset in [-worldWidth, CGFloat.zero, worldWidth] {
                let box = CGRect(x: x + offset, y: y, width: worldWidth, height: worldWidth / 2)
                if rect.intersects(box) {
                    earth?.draw(in: box)
                    source.clouds?.draw(in: box, blendMode: .normal, alpha: CGFloat(source.snapshot.layers.opacity))
                }
            }
            for kind in DutyOrbitLine.allCases {
                guard let runs = groundLines[kind] else { continue }
                for run in runs {
                    let line = UIBezierPath()
                    line.lineWidth = kind.width
                    append(run, to: line)
                    kind.color.setStroke()
                    line.stroke()
                }
            }
            if source.snapshot.layers.showImaging, let frame = source.snapshot.projection,
               let center = frame.center, let focus = source.snapshot.focus {
                let beam = UIBezierPath()
                beam.lineWidth = 2
                append(DutySurfaceSurvey.arc(focus, center), to: beam)
                source.snapshot.payloadTint.setStroke()
                beam.stroke()
                if frame.hasFrame {
                    let path = UIBezierPath()
                    path.lineWidth = 3
                    append(source.snapshot.payloadPath,to:path)
                    path.stroke()
                }
            }
            for path in paths.strokes { drawPath(path) }
            var reserved: [CGRect] = []
            for point in source.snapshot.survey.points {
                let p = project(point)
                let box = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                let dot = UIBezierPath(ovalIn: box)
                DutyOrbitLine.measure.color.setFill()
                dot.fill()
                UIColor.black.setStroke()
                dot.stroke()
                reserved.append(box)
            }
            for contact in source.snapshot.contacts where source.snapshot.shows(contact) {
                let p = project(contact.station.point)
                guard bounds.contains(p) else { continue }
                let box = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
                let dot = UIBezierPath(ovalIn: box)
                (contact.visible ? UIColor.systemMint : .white).setFill()
                dot.fill()
                UIColor.black.setStroke()
                dot.stroke()
                reserved.append(box)
            }
            let marks = source.snapshot.vehicles.map { item -> DutyOrbitGlyph.Mark in
                let point = project(item.point)
                var next = item.forward.map(project)
                if let other = next, abs(other.x - point.x) > worldWidth / 2 { next = nil }
                return .init(vehicle: item, point: point, next: next)
            }
            displayed = DutyOrbitGlyph.draw(marks, in: bounds, labels: source.snapshot.labels, excluding: reserved)
            for marker in displayed {
                let p = marker.point
                reserved.append(CGRect(x: p.x - 75, y: p.y - 46, width: 150, height: 92))
            }
            if source.places { drawPlaceNames(reserved) }
        }

        private func drawPath(_ path: DutyOrbitStroke) {
            let line = UIBezierPath()
            line.lineWidth = path.palette == 0 ? 2.8 : 1.25
            line.lineJoinStyle = .round
            if path.past { line.setLineDash([5, 4], count: 2, phase: 0) }
            append(path.points.lazy.map(\.point), to: line)
            DutyOrbitGlyph.color(path.palette).withAlphaComponent(path.palette == 0 ? (path.past ? 0.65 : 1) : (path.past ? 0.17 : 0.35)).setStroke()
            line.stroke()
        }

        private func append(_ points: some Sequence<DutyGlobe.Point>, to line: UIBezierPath) {
            var previous: CGPoint?
            for pt in points {
                let p = project(pt)
                if let last = previous {
                    let delta = p.x - last.x
                    if abs(delta) > worldWidth / 2 {
                        let offset = delta < 0 ? worldWidth : -worldWidth
                        line.addLine(to: CGPoint(x: p.x + offset, y: p.y))
                        line.move(to: CGPoint(x: last.x - offset, y: last.y))
                    }
                    line.addLine(to: p)
                } else { line.move(to: p) }
                previous = p
            }
        }

        private func drawPlaceNames(_ reserved: [CGRect]) {
            var taken = reserved
            let maxRank = scale > 5 ? 6 : scale > 2 ? 5 : 3
            let limit = min(36, max(6, Int(bounds.width * bounds.height / 11_000)))
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = CGSize(width: 0, height: 1)
            for place in DutyWorldPlace.catalog {
                guard place.rank <= maxRank, taken.count < limit + reserved.count else { break }
                let p = project(place.point)
                guard bounds.contains(p) else { continue }
                let name = place.name as NSString
                let style: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: place.isCountry ? 13 : 11, weight: .semibold),
                    .foregroundColor: UIColor.white, .shadow: shadow
                ]
                let size = name.size(withAttributes: style)
                let rect = CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height)
                guard bounds.insetBy(dx: 4, dy: 5).contains(rect), !taken.contains(where: { $0.intersects(rect) }) else { continue }
                name.draw(in: rect, withAttributes: style)
                taken.append(rect.insetBy(dx: -8, dy: -6))
            }
        }

        @objc private func tapWorld(_ tap: UITapGestureRecognizer) {
            let point = tap.location(in: self)
            func d(_ mark: DutyOrbitGlyph.Mark) -> CGFloat { hypot(mark.point.x - point.x, mark.point.y - point.y) }
            guard let source, !source.snapshot.survey.active else { return }
            if let mark = displayed.min(by: { d($0) < d($1) }), d(mark) < 24 {
                if !mark.neighbours.isEmpty, let cluster = source.snapshot.cluster { cluster([mark.vehicle.id] + mark.neighbours) }
                else { source.select(mark.vehicle.id) }
            } else if let hit = paths.hit(point, wrap: worldWidth, project: { self.project($0) }) {
                if hit.id != source.snapshot.track?.id { source.select(hit.id) }
                source.seek(hit.date)
            }
        }

        @objc private func holdWorld(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let point = ground(press.location(in: self)) else { return }
            source?.pick(point)
        }

        @objc private func panWorld(_ pan: UIPanGestureRecognizer) {
            guard worldWidth > 0 else { return }
            if pan.state == .began { source?.following = false }
            let delta = pan.translation(in: self)
            pan.setTranslation(.zero, in: self)
            latitude += Double(delta.y / worldWidth) * 360
            longitude -= Double(delta.x / worldWidth) * 360
            adjust()
        }

        @objc private func zoomWorld(_ pinch: UIPinchGestureRecognizer) {
            if pinch.state == .began { source?.following = false }
            let touch = pinch.location(in: self)
            let anchor = ground(touch)
            scale = max(0.55, min(18, scale * pinch.scale))
            pinch.scale = 1
            if let anchor, let shifted = ground(touch) {
                longitude += anchor.longitude - shifted.longitude
                latitude += anchor.latitude - shifted.latitude
            }
            adjust()
        }
    }
}
