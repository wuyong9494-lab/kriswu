import Foundation

/// WGS84 local region. The old sphere-based area and grid are preserved only for
/// compatibility. Point selection and the new union analysis use the WGS84 ellipsoid.
struct DutyImagingRegion: Sendable {
    typealias Point = DutyGlobe.Point
    typealias Station = DutyGlobe.Station
    typealias Issue = DutyImaging.Issue
    typealias XY = SIMD2<Double>
    let center: Station
    let vertices: [Point]
    let samples: [Point]
    let area: Double
    let ellipsoidAreaKM2: Double
    let outline, cells: [XY]
    let anchor: XY
    let extent: XY

    static func rectangle(_ a: Point, _ b: Point) -> [Point] {
        [a, Point(latitude: a.latitude, longitude: b.longitude, altitude: a.altitude),
         b, Point(latitude: b.latitude, longitude: a.longitude, altitude: b.altitude)]
    }

    static func valid(_ p: Point) -> Bool {
        (-90...90).contains(p.latitude) && (-180...180).contains(p.longitude) && (-0.5...10).contains(p.altitude)
    }

    static let circleName = "圆形参考点"
    var circleRadiusKM: Double? {
        guard center.name == Self.circleName, let north = vertices.first else { return nil }
        return min(240, max(0.1, DutySurfaceSurvey.leg(center.point, north).distance))
    }

    init(_ vertices: [Point], circleCenter: Point? = nil) throws {
        guard (3...64).contains(vertices.count), vertices.allSatisfy(Self.valid),
              vertices.allSatisfy({ abs($0.latitude) < 85 }) else {
            throw Issue("区域需 3 至 64 个有效顶点，纬度在南北纬 85° 以内。")
        }
        let ref = vertices[0]
        guard vertices.allSatisfy({ $0.altitude == ref.altitude }) else {
            throw Issue("区域分析需使用统一椭球高。")
        }
        let rad = DutyGlobe.radians, radius = DutyGlobe.radius
        let sinLat = sin(ref.latitude * rad), cosLat = cos(ref.latitude * rad)
        func wrap(_ lon: Double) -> Double {
            (lon + 540).truncatingRemainder(dividingBy: 360) - 180
        }
        let sphere = vertices.map { p in
            XY(wrap(p.longitude-ref.longitude) * rad * radius * cosLat,
               (sin(p.latitude * rad) - sinLat) * radius / cosLat)
        }
        let projection = DutyImagingCoverage.Projection(reference: ref)
        let plane = vertices.map(projection.project)
        let lo = XY(plane.map(\.x).min() ?? 0, plane.map(\.y).min() ?? 0)
        let hi = XY(plane.map(\.x).max() ?? 0, plane.map(\.y).max() ?? 0)
        let span = hi - lo
        guard span.x > 0.001, span.y > 0.001, max(span.x, span.y) <= 500,
              vertices.allSatisfy({ abs(wrap($0.longitude-ref.longitude)) < 12 }) else {
            throw Issue("请选择宽高 1 米至 500 千米的局部区域，跨度过大请分区。")
        }
        let count = plane.count
        func cross(_ a: XY, _ b: XY) -> Double { a.x * b.y - a.y * b.x }
        func intersects(_ a: XY, _ b: XY, _ c: XY, _ d: XY) -> Bool {
            for i in 0...1 where max(a[i], b[i]) < min(c[i], d[i]) || max(c[i], d[i]) < min(a[i], b[i]) {
                return false
            }
            return cross(b-a, c-a) * cross(b-a, d-a) <= 0 && cross(d-c, a-c) * cross(d-c, b-c) <= 0
        }
        var twiceArea = 0.0, weighted = XY.zero
        for i in plane.indices {
            let a = plane[i], b = plane[(i+1) % count]
            guard hypot(b.x-a.x, b.y-a.y) >= 0.001 else { throw Issue("相邻顶点太近，请去掉重复点。") }
            for j in plane.indices.dropFirst(i + 2) where i != 0 || j != count-1 {
                if intersects(a, b, plane[j], plane[(j+1) % count]) { throw Issue("区域边界相交，请按顺序选点。") }
            }
            let weight = cross(a, b)
            twiceArea += weight
            weighted += (a + b) * weight
        }
        guard abs(twiceArea) >= 0.000002 else { throw Issue("请圈定有效面积。") }
        func contains(_ p: XY) -> Bool {
            var inside = false
            for i in plane.indices {
                let a = plane[i], b = plane[(i+1) % count]
                if (a.y > p.y) != (b.y > p.y), p.x < (b.x-a.x) * (p.y-a.y) / (b.y-a.y) + a.x {
                    inside.toggle()
                }
            }
            return inside
        }
        var grid: [XY] = []
        for row in 0..<8 {
            for col in 0..<8 {
                let position = lo + span * XY(Double(col)+0.5, Double(row)+0.5) / 8
                if contains(position) { grid.append(position) }
            }
        }
        // Narrow diagonal regions may contain no 8×8 cell center. Select the
        // midpoint of the widest interior interval between vertex-latitude events.
        if grid.isEmpty {
            let ys = Set(plane.map(\.y)).sorted()
            var widest = 0.0
            for (a,b) in zip(ys,ys.dropFirst()) {
                let y = (a+b)/2
                var hits = [Double]()
                for i in plane.indices {
                    let p = plane[i], q = plane[(i+1)%count]
                    if (p.y > y) != (q.y > y) { hits.append(p.x + (q.x-p.x) * (y-p.y)/(q.y-p.y)) }
                }
                hits.sort()
                for j in stride(from: 1, to: hits.count, by: 2) where hits[j]-hits[j-1] > widest {
                    widest = hits[j]-hits[j-1]
                    grid = [XY((hits[j]+hits[j-1])/2,y)]
                }
            }
        }
        guard !grid.isEmpty else { throw Issue("请检查区域边界。") }
        let centroid = weighted / (3 * twiceArea)
        func distance(_ p: XY) -> Double { hypot((p-centroid).x, (p-centroid).y) }
        // A concave polygon's actual centroid may lie outside the polygon.
        let aim: XY
        if let circleCenter {
            // A projected polygon centroid drifts away from the geodesic centre,
            // particularly near the poles. Never infer a circle from a polygon.
            guard vertices.count == 64, Self.valid(circleCenter), circleCenter.altitude == ref.altitude,
                  contains(projection.project(circleCenter)) else { throw Issue("请检查圆形区域的参考点。") }
            let distanceKM = DutySurfaceSurvey.leg(circleCenter, ref).distance
            guard (0.099999...240.000001).contains(distanceKM),
                  vertices.allSatisfy({ abs(DutySurfaceSurvey.leg(circleCenter, $0).distance - distanceKM) < 1e-6 }) else {
                throw Issue("圆心与边界不一致，请重新圈定区域。")
            }
            aim = projection.project(circleCenter)
            self.center = Station(name: Self.circleName, point: circleCenter)
        } else {
            aim = contains(centroid) ? centroid : (grid.min { distance($0) < distance($1) } ?? grid[0])
            self.center = Station(name: "区域参考点", point: projection.coordinate(aim))
        }
        self.area = abs(sphere.indices.reduce(0) { $0 + cross(sphere[$1],sphere[($1+1)%count]) }) / 2
        self.ellipsoidAreaKM2 = abs(twiceArea)/2
        self.vertices = vertices
        self.samples = grid.map(projection.coordinate)
        self.outline = plane.map { $0 - lo }
        self.cells = grid.map { $0 - lo }
        self.anchor = aim - lo
        self.extent = span
    }

    /// Bit n corresponds to the nth interior equal-area sample. Pointing at
    /// the reference point, clip the circular view cone to the local horizon.
    func footprint(at satellite: Point, halfAngle: Double) -> UInt64 {
        let origin = satellite.ecef, ray = center.point.ecef - origin
        let cosine = cos(halfAngle * DutyGlobe.radians)
        let norm = sqrt((ray * ray).sum())
        var bits: UInt64 = 0
        for (i, site) in samples.enumerated() {
            let eye = DutyGlobeAccess.Observer(site)
            let v = eye.origin - origin
            if (eye.up * v).sum() <= 0, (ray * v).sum() >= norm * cosine * sqrt((v * v).sum()) {
                bits |= UInt64(1) << i
            }
        }
        return bits
    }
}

/// GeoJSON uses longitude, latitude, optional height in metres, in that order.
/// Reject holes, unsupported geometries and oversized files instead of silently
/// dropping targets or interpreting other coordinate systems as WGS84.
enum DutyImagingImport {
    typealias Point = DutyGlobe.Point
    typealias Issue = DutyImaging.Issue
    case points([Point])
    case line([Point])
    case polygon(DutyImagingRegion)

    private struct Record: Decodable {
        let type: String
        var coordinates: Coordinates?
        var geometry: Shape?
        var features: [Shape]?
    }
    private struct Shape: Decodable {
        let type: String
        let coordinates: Coordinates?
        let geometry: Geometry?
    }
    private struct Geometry: Decodable {
        let type: String
        let coordinates: Coordinates
    }
    private enum Coordinates: Decodable {
        case point([Double])
        case group([[Double]])
        case polygon([[[Double]]])
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let a = try? container.decode([Double].self) { self = .point(a) }
            else if let b = try? container.decode([[Double]].self) { self = .group(b) }
            else { self = .polygon(try container.decode([[[Double]]].self)) }
        }
    }

    static let maxBytes = 256 * 1024
    static func parse(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw Issue("GeoJSON 文件不能超过 256 KB。") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["crs"] == nil,
              let object = try? JSONDecoder().decode(Record.self, from: data) else {
            throw Issue("请使用 WGS84 标准 GeoJSON 文件。")
        }
        let unsupported = Issue("支持单点、点集、一条线路或一个无孔多边形。")
        func coordinate(_ c: [Double]) throws -> Point {
            guard (2...3).contains(c.count) else { throw unsupported }
            let p = Point(latitude: c[1], longitude: c[0], altitude: c.count == 3 ? c[2]/1000 : 0)
            guard DutyImagingRegion.valid(p) else { throw Issue("坐标或高度超出范围，请核对经纬顺序。") }
            return p
        }
        var points = [Point]()
        var path: [Point]?
        var region: DutyImagingRegion?
        func append(_ type: String, _ coordinates: Coordinates?) throws {
            switch (type, coordinates) {
            case ("Point", .point(let p)): points.append(try coordinate(p))
            case ("LineString", .group(let list)):
                guard path == nil, (2...64).contains(list.count) else { throw unsupported }
                path = try list.map(coordinate)
            case ("MultiPoint", .group(let list)):
                guard !list.isEmpty, list.count <= 64 else { throw unsupported }
                points += try list.map(coordinate)
            case ("Polygon", .polygon(let groups)):
                guard region == nil, groups.count == 1, let ring = groups.first,
                      (4...65).contains(ring.count), ring.first == ring.last else { throw unsupported }
                region = try DutyImagingRegion(ring.dropLast().map(coordinate))
            default: throw unsupported
            }
            guard points.count <= 64 else { throw Issue("单次最多分析 64 个点。") }
        }
        switch object.type {
        case "Feature":
            guard let shape = object.geometry else { throw unsupported }
            try append(shape.type, shape.coordinates)
        case "FeatureCollection":
            for feature in object.features ?? [] {
                guard feature.type == "Feature", let g = feature.geometry else { throw unsupported }
                try append(g.type, g.coordinates)
            }
        default: try append(object.type, object.coordinates)
        }
        if let path {
            guard region == nil, points.isEmpty else { throw unsupported }
            return .line(path)
        }
        if let region {
            guard points.isEmpty else { throw unsupported }
            return .polygon(region)
        }
        guard !points.isEmpty else { throw unsupported }
        return .points(points)
    }
}
