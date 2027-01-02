import Foundation

/// Geometric footprint on the reference-height WGS84 surface.
/// An ideal circular frame or an ideal pushbroom line held at constant angles in the
/// rotating local orbital basis. No recorded attitude, DEM or cloud mask is assumed.
struct DutyImagingSwath: Sendable {
    typealias Point = DutyGlobe.Point
    typealias V = SIMD3<Double>
    let boundary: [Point]
    let start, end: Date
    var coveragePercent: Double?
    var width: Double?
    private(set) var scanCount = 0

    /// Replay uses the actual boundary stations of make(). Only the leading edge
    /// between samples is interpolated. Integration always uses the full polygon.
    func boundary(until instant: Date) -> [Point] {
        if instant < start { return [] }
        guard instant < end, scanCount >= 2, boundary.count == 2*scanCount + 30 else { return boundary }
        let progress = instant.timeIntervalSince(start)/end.timeIntervalSince(start)
        let span = progress*Double(scanCount - 1)
        let index = min(Int(span),scanCount-2)
        let last = boundary.count - 16
        var result = Array(boundary[0...index])
        let t = span-Double(index)
        func interpolate(_ i: Int, _ j: Int) -> Point {
            let a = boundary[i], b = boundary[j]
            let lon = a.longitude + (b.longitude-a.longitude).remainder(dividingBy:360)*t
            return Point(latitude:a.latitude+(b.latitude-a.latitude)*t,
                         longitude:lon.remainder(dividingBy:360), altitude:a.altitude)
        }
        if t > 0 {
            result.append(interpolate(index,index+1))
            result.append(interpolate(last-index,last-index-1))
        }
        result.append(contentsOf:boundary[(last-index)...])
        return result
    }

    /// Solve the near intersection first. For nonzero ellipsoidal heights the
    /// offset ellipsoid is only a seed. Refine along the ray against geodetic h.
    static func intersect(origin: V, ray: V, height: Double) -> Point? {
        let a = Point.wgs84A + height
        let b = Point.wgs84A * sqrt(1 - Point.wgs84E2) + height
        let axes = V(a,a,b)
        let eye = origin / axes, line = ray / axes
        let A = (line * line).sum(), B = (line * eye).sum(), C = (eye * eye).sum() - 1
        let discriminant = B * B - A * C
        guard C > 0, B < 0, discriminant > 0, A > 0 else { return nil }
        var t = C / (-B + sqrt(discriminant))
        for _ in 0..<6 {
            guard t > 0, t.isFinite else { return nil }
            let p = DutyGlobeOEM.State.geodetic(origin + t * ray)
            let delta = p.altitude - height
            let derivative = (DutyGlobeAccess.Observer(p).up * ray).sum()
            guard derivative < -1e-9 else { return nil }
            if abs(delta) < 1e-8 { return Point(latitude: p.latitude, longitude: p.longitude, altitude: height) }
            t -= delta / derivative
        }
        return nil
    }

    static func make(sensor: DutyImaging.Sensor, track: DutyGlobe.Track, target: Point,
                     best: DutyImaging.Geometry) -> Self? {
        guard let angle = sensor.halfAngle, (0.01...30).contains(angle) else { return nil }
        let rad = DutyGlobe.radians
        let pitch = best.pitch * rad, roll = best.roll * rad
        let hp = angle * rad
        func strike(_ p: Point, _ basis: DutyImaging.Basis, _ u: Double, _ v: Double) -> Point? {
            let across = cos(roll) * basis.right - sin(roll) * basis.down
            let axis = sin(roll) * basis.right + cos(roll) * basis.down
            let pointing = sin(pitch) * basis.forward + cos(pitch) * axis
            let along = cos(pitch) * basis.forward - sin(pitch) * axis
            return intersect(origin: p.ecef, ray: pointing + across * u + along * v, height: target.altitude)
        }
        let span = sensor.scanSeconds ?? 0
        let a = best.instant.addingTimeInterval(-span/2), b = best.instant.addingTimeInterval(span/2)
        var ring = [Point]()
        if span > 0 {
            guard span <= 300 else { return nil }
            var other = [Point]()
            let steps = max(12, Int(ceil(span / 1.5)))
            for i in 0...steps {
                let time = i == steps ? b : a.addingTimeInterval(span * Double(i) / Double(steps))
                guard let p = track.position(at: time), let basis = DutyImaging.basis(p, track, time),
                      let left = strike(p, basis, -tan(hp), 0), let right = strike(p, basis, tan(hp), 0) else { return nil }
                ring.append(left)
                other.append(right)
            }
            // A line camera projects to a curve on the ellipsoid, including the first and last lines.
            func cap(_ date: Date, _ sign: Double) -> Bool {
                guard let p = track.position(at: date), let basis = DutyImaging.basis(p, track, date) else { return false }
                for i in 1..<16 {
                    let offset = (Double(i) / 8 - 1) * sign * hp
                    guard let point = strike(p, basis, tan(offset), 0) else { return false }
                    ring.append(point)
                }
                return true
            }
            guard cap(b, 1) else { return nil }
            ring.append(contentsOf: other.reversed())
            guard cap(a, -1) else { return nil }
        } else {
            for i in 0..<192 {
                let phase = Double(i) * .pi / 96
                guard let p = strike(best.satellite, best.basis, tan(hp) * cos(phase), tan(hp) * sin(phase)) else { return nil }
                ring.append(p)
            }
        }
        var result = Self(boundary:ring,start:a,end:b)
        if span > 0 { result.scanCount = (ring.count-30)/2 }
        if let left = strike(best.satellite, best.basis, -tan(hp), 0),
           let right = strike(best.satellite, best.basis, tan(hp), 0) {
            result.width = DutySurfaceSurvey.leg(left,right).distance
        }
        return result
    }
}

/// Polygon intersection and union in a WGS84 cylindrical equal-area map.
/// Event slices use the measured x intersections, including partial cells and overlap.
/// Frame masks from 805 are kept only for backwards-compatible coarse checks.
struct DutyImagingCoverage: Sendable {
    typealias Point = DutyGlobe.Point
    typealias XY = SIMD2<Double>
    typealias Candidate = DutyImaging.Candidate
    let coveragePercent, overlapPercent, areaKM2: Double
    let outline: [XY]
    let footprints: [[XY]]
    let trackNames: [String]
    let highDensity: Bool
    let scenes: Int
    let plan: [Contribution]
    let completedAt: Date?
    let indices: [Int]
    let selection: Selection?
    let increments: [Double]
    let ownCoverage: [String: Double]?

    struct Contribution: Identifiable, Sendable {
        let id: String
        let percent: Double
    }

    /// q(phi) from the ellipsoidal equal-area projection, robust across ±180°.
    struct Projection {
        let reference: Point
        /// A footprint crossing this chart's cut (180° from the target) may
        /// enclose a pole. Do not close it by a false edge across the region.
        func supports(_ ring: [Point]) -> Bool {
            guard ring.count >= 3, let last = ring.last else { return false }
            var previous = (last.longitude - reference.longitude).remainder(dividingBy: 360)
            for point in ring {
                let current = (point.longitude - reference.longitude).remainder(dividingBy: 360)
                guard abs(point.latitude) < 90, abs(current - previous) < 180 else { return false }
                previous = current
            }
            return true
        }
        private static func q(_ latitude: Double) -> Double {
            let e = sqrt(Point.wgs84E2), s = sin(latitude * DutyGlobe.radians)
            return (1 - e * e) * (s / (1 - e*e*s*s) + atanh(e * s) / e)
        }
        func project(_ p: Point) -> XY {
            let k = cos(reference.latitude * DutyGlobe.radians)
            let d = (p.longitude - reference.longitude).remainder(dividingBy: 360)
            return XY(d * DutyGlobe.radians * Point.wgs84A * k,
                      (Self.q(p.latitude) - Self.q(reference.latitude)) * Point.wgs84A / (2*k))
        }

        /// Inverse only for local regions within 85° of the equator.
        func coordinate(_ xy: XY) -> Point {
            let rad = DutyGlobe.radians, a = Point.wgs84A, e2 = Point.wgs84E2
            let k = cos(reference.latitude * rad)
            let longitude = (reference.longitude + xy.x/(rad*a*k)).remainder(dividingBy: 360)
            let q = Self.q(reference.latitude) + xy.y * 2 * k/a
            var phi = reference.latitude * rad
            for _ in 0..<9 {
                let s = sin(phi), f = 1 - e2*s*s
                let correction = (Self.q(phi/rad) - q) * f*f / (2*(1-e2)*cos(phi))
                phi -= correction
                if abs(correction) < 1e-14 { break }
            }
            return Point(latitude: phi/rad, longitude: longitude, altitude: reference.altitude)
        }
    }

    private struct Edge {
        let owner: Int
        let x, lo, hi, slope: Double
        func value(_ y: Double) -> Double { x + (y-lo) * slope }
    }

    private static func area(_ polygon: [XY]) -> Double {
        var twice = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i+1)%polygon.count]
            twice += a.x*b.y - a.y*b.x
        }
        return abs(twice)/2
    }

    static func analyze(region: DutyImagingRegion, rows: inout [Candidate]) throws -> Self? {
        let projection = Projection(reference: region.center.point)
        let project = projection.project
        let target = region.vertices.map(project)
        let shapeArea = area(target)
        guard shapeArea > 0, let low = target.map(\.y).min(), let high = target.map(\.y).max() else { return nil }
        let indices = rows.indices.filter { rows[$0].swath.map { projection.supports($0.boundary) } == true }
            .sorted { a,b in
                let left = rows[a].swath!.end, right = rows[b].swath!.end
                return left == right ? a < b : left < right
            }
        guard !indices.isEmpty else { return nil }
        let polygons = indices.map { rows[$0].swath!.boundary.map(project) }
        let owners = indices.map { rows[$0].track }
        var edges = [Edge](), breaks = Set(target.map(\.y))
        func add(_ polygon: [XY], _ owner: Int) {
            for i in polygon.indices {
                var p = polygon[i], q = polygon[(i+1) % polygon.count]
                if p.y > q.y { swap(&p,&q) }
                guard p.y != q.y, q.y > low, p.y < high else { continue }
                edges.append(Edge(owner: owner, x: p.x, lo: p.y, hi: q.y, slope: (q.x-p.x)/(q.y-p.y)))
                if p.y > low { breaks.insert(p.y) }
                if q.y < high { breaks.insert(q.y) }
            }
        }
        add(target, -1)
        for (i,polygon) in polygons.enumerated() { add(polygon,i) }
        edges.sort { $0.lo < $1.lo }
        // With all edge crossings included, interval lengths are piecewise affine,
        // so the midpoint rule is exact for the projected piecewise-linear boundaries.
        var comparisons = 0, highDensity = breaks.count > 4096
        if !highDensity {
            outer: for (i,a) in edges.enumerated() {
                if i % 32 == 0 { try Task.checkCancellation() }
                for b in edges[(i+1)...] {
                    if b.lo >= a.hi { break }
                    comparisons += 1
                    if comparisons > 500_000 || breaks.count > 4096 { highDensity = true; break outer }
                    guard b.slope != a.slope else { continue }
                    let y0 = max(low,b.lo), y1 = min(high,a.hi,b.hi)
                    let y = y0 + (b.value(y0)-a.value(y0)) / (a.slope-b.slope)
                    if y > y0 && y < y1 { breaks.insert(y) }
                }
            }
        }
        // Bound memory and latency for dense constellations. This mode is identified in results.
        if highDensity {
            breaks = Set(target.map(\.y))
            for k in 1..<1024 { breaks.insert(low+(high-low)*Double(k)/1024) }
        }
        let levels = breaks.sorted()
        var union = 0.0, repeated = 0.0
        var areaByIndex = [Double](repeating: 0, count: indices.count)
        var byTrack = [String: Double]()
        var byScene = [Double](repeating:0,count:indices.count)
        var membership: UInt64 = 0
        var partitions = [UInt64:Double]()
        var collect = indices.count <= 64
        var last = -1
        var next = 0, active = [Edge]()
        for (j,y0) in levels.dropLast().enumerated() {
            if j % 8 == 0 { try Task.checkCancellation() }
            let dy = levels[j+1] - y0, y = y0 + 0.5*dy
            while next < edges.count && edges[next].lo <= y {
                active.append(edges[next]); next += 1
            }
            active.removeAll { $0.hi <= y }
            var events = active.map { ($0.value(y), $0.owner) }
            events.sort { $0.0 < $1.0 }
            var inside = false, previous = 0.0, began = [Int:Double]()
            membership = 0
            var earliest: Int?
            for (x,i) in events {
                if inside, let first = earliest, x > previous {
                    let area = (x-previous)*dy
                    union += area
                    if began.count > 1 { repeated += area }
                    byTrack[owners[first], default: 0] += area
                    byScene[first] += area
                    if collect && membership != 0 {
                        partitions[membership,default:0] += area
                        if partitions.count > 8192 { collect = false; partitions.removeAll() }
                    }
                    last = max(last, first)
                }
                if i < 0 {
                    if inside {
                        for (key,entry) in began { areaByIndex[key] += dy*(x-entry) }
                    } else {
                        for key in Array(began.keys) { began[key] = x }
                    }
                    inside.toggle()
                } else if let entry = began.removeValue(forKey: i) {
                    if inside { areaByIndex[i] += dy*(x-entry) }
                    if i == earliest { earliest = began.keys.min() }
                } else {
                    began[i] = x
                    earliest = min(earliest ?? i, i)
                }
                if i >= 0 && collect { membership ^= UInt64(1) << i }
                previous = x
            }
        }
        func percent(_ area: Double) -> Double { min(100, max(0, 100 * area / shapeArea)) }
        for (i,row) in indices.enumerated() { rows[row].swath?.coveragePercent = percent(areaByIndex[i]) }
        var plan: [Contribution] = []
        for (name, area) in byTrack {
            plan.append(Contribution(id: name, percent: percent(area)))
        }
        plan.sort { a, b in
            if a.percent == b.percent { return a.id < b.id }
            return a.percent > b.percent
        }
        let completed = last >= 0 && !highDensity && percent(union) >= 99.999999 ? rows[indices[last]].swath?.end : nil
        let selection = try select(indices:indices,partitions:partitions,chronological:byScene,
                                   highDensity:highDensity,percent:percent(union))
        var ownCoverage: [String:Double]?
        if collect {
            var masks = [String:UInt64]()
            for i in owners.indices { masks[owners[i],default:0] |= UInt64(1) << i }
            ownCoverage = masks.mapValues { mask in
                var area = 0.0
                for (bits,part) in partitions where bits & mask != 0 { area += part }
                return percent(area)
            }
        }
        return Self(coveragePercent: percent(union), overlapPercent: percent(repeated), areaKM2: shapeArea,
                    outline: target, footprints: polygons, trackNames: owners, highDensity: highDensity,
                    scenes: indices.count, plan: plan, completedAt: completed, indices:indices,
                    selection:selection, increments:byScene.map(percent), ownCoverage:ownCoverage)
    }
}
