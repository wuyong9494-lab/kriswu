import Foundation

/// Horizontal distances in km. Never include the altitude of a tapped vehicle.
/// Vincenty's inverse on WGS84, with an explicit spherical result for the
/// near-antipodal cases in which the iteration does not converge.
enum DutySurfaceSurvey {
    typealias Point = DutyGlobe.Point

    struct Leg: Sendable {
        let distance: Double
        let bearing: Double?
        let approximate: Bool
    }

    static func leg(_ p: Point, _ q: Point) -> Leg {
        let rad = DutyGlobe.radians, f = 1 / 298.257223563
        let a = 6378.137, b = a * (1 - f)
        let u1 = atan((1-f) * tan(p.latitude * rad)), u2 = atan((1-f) * tan(q.latitude * rad))
        let s1 = sin(u1), c1 = cos(u1), s2 = sin(u2), c2 = cos(u2)
        let delta = (q.longitude-p.longitude).remainder(dividingBy: 360) * rad
        var lambda = delta
        for _ in 0..<64 {
            let x = c2 * sin(lambda), y = c1 * s2 - s1 * c2 * cos(lambda)
            let s = hypot(x, y), c = s1 * s2 + c1 * c2 * cos(lambda)
            guard s > 1e-14 else {
                if c < 0 { break }
                return .init(distance: 0, bearing: nil, approximate: false)
            }
            let sigma = atan2(s, c)
            let alphaSin = c1 * x / s
            let alphaCos2 = max(0, 1 - alphaSin * alphaSin)
            let m = alphaCos2 < 1e-14 ? 0 : c - 2 * s1 * s2 / alphaCos2
            let n = 2 * m * m - 1
            let k = f / 16 * alphaCos2 * (4 + f * (4 - 3 * alphaCos2))
            let next = delta + (1 - k) * f * alphaSin * (sigma + k * s * (m + k * c * n))
            if abs(next-lambda) <= 1e-13 {
                let u = alphaCos2 * (a*a - b*b) / (b*b)
                let scale = 1 + u/16384 * (4096 + u * (-768 + u * (320 - 175*u)))
                let t = u/1024 * (256 + u * (-128 + u * (74 - 47*u)))
                let last = t/6 * m * (4 * s * s - 3) * (4 * m * m - 3)
                let correction = t * s * (m + t/4 * (c * n - last))
                let direction = (atan2(x,y)/rad + 360).truncatingRemainder(dividingBy: 360)
                return .init(distance: b * scale * (sigma-correction),
                             bearing: abs(p.latitude) == 90 ? nil : direction, approximate: false)
            }
            lambda = next
        }
        let angle = acos(min(1, max(-1, p.normal.dot(q.normal))))
        return .init(distance: DutyGlobe.radius * angle, bearing: nil, approximate: true)
    }

    /// Densify for drawing on a sphere only. The metric uses the ellipsoid above.
    /// Never invent a route for antipodes with no unique great circle.
    static func arc(_ p: Point, _ q: Point) -> [Point] {
        let a = p.normal, b = q.normal
        let angle = acos(min(1, max(-1, a.dot(b))))
        guard angle < .pi - 1e-7 else { return [] }
        let n = max(1, Int(ceil(angle / (2 * DutyGlobe.radians))))
        return [p] + (1..<n).map { i in
            let step = angle * Double(i)/Double(n)
            return (a * sin(angle-step) + b * sin(step)).coordinate()
        } + [q]
    }

    /// Parameter along a projected segment. Reject cuts across a wrapping map and
    /// coincident samples rather than jumping to the wrong instant.
    static func hit(_ point: CGPoint, from a: CGPoint, to b: CGPoint, wrap: CGFloat? = nil)
        -> (fraction: Double, distance: CGFloat)? {
        let dx = b.x-a.x, dy = b.y-a.y
        if let wrap, abs(dx) > wrap/2 { return nil }
        let length2 = dx * dx + dy * dy
        guard length2.isFinite, length2 > 1e-10 else { return nil }
        let offsetX: CGFloat = point.x - a.x
        let offsetY: CGFloat = point.y - a.y
        let dotProduct: CGFloat = offsetX * dx + offsetY * dy
        let t: CGFloat = min(1, max(0, dotProduct / length2))
        let residualX: Double = Double(offsetX - t * dx)
        let residualY: Double = Double(offsetY - t * dy)
        let distance = hypot(residualX, residualY)
        return (Double(t), CGFloat(distance))
    }
}

/// A session-only measurement. It never changes a saved station or target.
struct DutyOrbitSurvey: Sendable {
    typealias Point = DutyGlobe.Point
    private(set) var points = [Point]()
    private(set) var region: DutyImagingRegion?
    var closed: Bool { region != nil }
    private(set) var issue: String?
    private(set) var revision = UUID()
    let active: Bool
    init(active: Bool = false) { self.active = active }

    var lines: [[Point]] {
        let loop = closed ? points + Array(points.prefix(1)) : points
        return zip(loop, loop.dropFirst()).map { DutySurfaceSurvey.arc($0, $1) }
    }

    mutating func append(_ point: Point) {
        guard (-90...90).contains(point.latitude), (-180...180).contains(point.longitude) else {
            issue = "测量点坐标超出范围，请重新选点。"
            return
        }
        guard !closed else { issue = "如需继续加点，请先取消闭合。"; return }
        guard points.count < 64 else { issue = "一次最多测量 64 个点。"; return }
        let next = Point(latitude: point.latitude, longitude: point.longitude)
        if let previous = points.last {
            guard DutySurfaceSurvey.leg(previous, next).distance > 1e-6 else { return }
            guard !DutySurfaceSurvey.arc(previous, next).isEmpty else {
                issue = "两点位于地球对侧，请先添加一个中间点。"
                return
            }
        }
        points.append(next)
        revision = UUID()
        issue = nil
    }

    mutating func undo() {
        if closed { region = nil } else { _ = points.popLast() }
        revision = UUID()
        issue = nil
    }

    mutating func closeLoop() {
        do {
            region = try DutyImagingRegion(points)
            revision = UUID()
            issue = nil
        } catch {
            issue = "面积仅支持不相交的局部区域，长宽 1 米至 500 千米，纬度在南北纬 85° 内。"
        }
    }
}
