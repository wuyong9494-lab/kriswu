import MapKit
import SceneKit
import UIKit

/// A small reusable set of UIKit labels stays readable regardless of latitude or perspective.
/// Cull back-facing names before projecting, then suppress overlaps in screen coordinates.
@MainActor
final class DutyPlaceLayer: UIView {
    private struct Mark {
        let place: DutyWorldPlace
        let n: DutyGlobe.Vector
        let p: SCNVector3
    }
    private static let marks = DutyWorldPlace.catalog.map { place -> Mark in
        let v = place.point.normal
        return Mark(place: place, n: v, p: .init(Float(v.x), Float(v.y), Float(v.z)))
    }
    private var pool = [UILabel]()
    private var viewNormal: DutyGlobe.Vector?
    private var height = 3.5

    func display(toward normal: DutyGlobe.Vector, distance: Double, enabled: Bool) {
        guard enabled else { isHidden = true; viewNormal = nil; return }
        isHidden = false
        if let previous = viewNormal, previous.dot(normal) > 0.99999998, height == distance { return }
        viewNormal = normal
        height = distance
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let view = superview as? SCNView, let normal = viewNormal, bounds.width > 0 else { return }
        let cutoff = 1 / height + 0.008
        let maxRank = height < 1.22 ? 6 : height < 1.55 ? 5 : height < 2.4 ? 4 : height < 4 ? 3 : 1
        var occupied = [CGRect]()
        // Keep the overview legible; major cities reappear as the user zooms.
        let areaPerLabel: CGFloat = height > 2.4 ? 15_000 : 8_500
        let limit = min(36, max(5, Int(bounds.width * bounds.height / areaPerLabel)))
        for mark in Self.marks {
            guard mark.place.rank <= maxRank, occupied.count < limit else { break }
            guard normal.dot(mark.n) > cutoff else { continue }
            let point = view.projectPoint(mark.p)
            let x = CGFloat(point.x), y = CGFloat(point.y)
            guard x.isFinite, y.isFinite, bounds.contains(.init(x: x, y: y)) else { continue }
            let big = mark.place.isCountry
            let index = occupied.count
            if pool.count == index {
                let label = UILabel()
                label.textAlignment = .center
                label.shadowColor = UIColor.black.withAlphaComponent(0.98)
                label.shadowOffset = .init(width: 0, height: 1)
                label.layer.shadowColor = UIColor.black.cgColor
                label.layer.shadowOpacity = 0.9
                label.layer.shadowRadius = 2
                label.layer.shadowOffset = .zero
                label.isAccessibilityElement = false
                pool.append(label)
                addSubview(label)
            }
            let label = pool[index]
            label.font = .systemFont(ofSize: big ? 13 : 11, weight: big ? .bold : .medium)
            label.textColor = big ? .white : UIColor(red: 0.80, green: 0.95, blue: 1, alpha: 1)
            label.text = mark.place.name
            let size = label.intrinsicContentSize
            let rect = CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height).integral
            guard bounds.insetBy(dx: 4, dy: 5).contains(rect), !occupied.contains(where: { $0.intersects(rect) }) else { continue }
            occupied.append(rect.insetBy(dx: -8, dy: -6))
            label.frame = rect
            label.isHidden = false
        }
        for label in pool.dropFirst(occupied.count) { label.isHidden = true }
    }
}

/// Reproject a single global equirectangular frame to the Web Mercator map.
/// All zoom levels reuse the same observation, with no tile requests for weather.
final class DutyWeatherOverlay: NSObject, MKOverlay {
    let boundingMapRect = MKMapRect.world
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let image: CGImage

    init?(_ source: CGImage) {
        let w = source.width, h = source.height
        guard w == 1024, h == 512 else { return nil }
        let rgb = CGColorSpaceCreateDeviceRGB()
        let mode = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let raw = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: rgb, bitmapInfo: mode),
              let output = CGContext(data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: w*4, space: rgb, bitmapInfo: mode),
              let src = raw.data, let dst = output.data else { return nil }
        raw.draw(source, in: .init(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        for i in 0..<w {
            let y = (Double(i) + 0.5) / Double(w)
            let latitude = atan(sinh(Double.pi * (1 - 2*y)))
            let row = max(0, min(h - 1, Int((0.5 - latitude / Double.pi) * Double(h))))
            dst.advanced(by: i*w*4).copyMemory(from: src.advanced(by: row*w*4), byteCount: w*4)
        }
        guard let frame = output.makeImage() else { return nil }
        image = frame
        super.init()
    }
}

final class DutyWeatherRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let weather = overlay as? DutyWeatherOverlay else { return }
        let world = rect(for: weather.boundingMapRect)
        context.saveGState()
        context.clip(to: rect(for: mapRect))
        context.setAlpha(0.46)
        context.translateBy(x: world.minX, y: world.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(weather.image, in: .init(origin: .zero, size: world.size))
        context.restoreGState()
    }
}
