import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A small local EPSG:4979 grid of sampling *nodes*. Elevations are WGS84
/// ellipsoidal metres. No datum conversion or extrapolation.
struct DutyImagingElevation: Sendable {
    typealias Issue = DutyImaging.Issue
    static let maxBytes = 4 * 1024 * 1024
    let rows, columns: Int
    private let latitude, longitude, rowStep, columnStep: Double
    private let values: [[Double]]

    private struct Grid: Decodable {
        let crs: String
        let row0_lat_deg, column0_lon_deg: Double
        let delta_lat_deg, delta_lon_deg: Double
        let ellipsoid_height_m: [[Double]]
        let no_data_value: Double?
    }

    let fileDigest: String?
    init(data: Data) throws {
#if canImport(CryptoKit)
        fileDigest = data.count <= Self.maxBytes ? SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() : nil
#else
        fileDigest = nil
#endif
        guard data.count <= Self.maxBytes else { throw Issue("高程网格文件上限 4 MB。") }
        guard let grid = try? JSONDecoder().decode(Grid.self, from: data),
              grid.crs == "EPSG:4979" else {
            throw Issue("仅接受 EPSG:4979 的 JSON 规则网格。请检查格式，不能含空值或使用海拔代替椭球高。")
        }
        let nodes = grid.ellipsoid_height_m
        let width = nodes.first?.count ?? 0
        guard (2...512).contains(nodes.count), (2...512).contains(width),
              nodes.allSatisfy({ $0.count == width }) else {
            throw Issue("网格应有 2 至 512 行和列，每行节点数一致。")
        }
        let lat = grid.row0_lat_deg, lon = grid.column0_lon_deg
        let dy = grid.delta_lat_deg, dx = grid.delta_lon_deg
        guard (-90...90).contains(lat), (-180...180).contains(lon),
              abs(dy) >= 1e-10, abs(dx) >= 1e-10,
              (-90...90).contains(lat + dy * Double(nodes.count - 1)),
              abs(dx) * Double(width - 1) < 180 else {
            throw Issue("请核对首个节点与行列步长，经度总跨度应小于 180°。")
        }
        for row in nodes {
            guard row.allSatisfy({ (-500...10_000).contains($0) && $0 != grid.no_data_value }) else {
                throw Issue("网格含缺测值或椭球高超出 −500 至 10,000 米，未使用该网格。")
            }
        }
        rows = nodes.count
        columns = width
        latitude = lat
        longitude = lon
        rowStep = dy
        columnStep = dx
        values = nodes
    }

    func node(row: Int, column: Int) -> DutyGlobe.Point? {
        guard (0..<rows).contains(row), (0..<columns).contains(column) else { return nil }
        return DutyGlobe.Point(latitude: latitude + Double(row) * rowStep,
                     longitude: (longitude + Double(column) * columnStep).remainder(dividingBy:360),
                     altitude: values[row][column]/1000)
    }

    /// Handle either row order and grids spanning ±180°. The small tolerance
    /// is only for roundoff on the terminal node; never snap to the nearest cell.
    func heightMetres(at p: DutyGlobe.Point) -> Double? {
        guard (-90...90).contains(p.latitude), (-180...180).contains(p.longitude) else { return nil }
        func locate(_ delta: Double, _ step: Double, _ count: Int) -> (Int,Double)? {
            let value = delta / step, high = Double(count-1)
            let tolerance = min(0.001, 1e-13 / abs(step))
            guard value >= -tolerance, value <= high+tolerance else { return nil }
            let normalized = min(high,max(0,value))
            let i = min(count-2, Int(normalized))
            return (i, normalized-Double(i))
        }
        let dx = (p.longitude - longitude).remainder(dividingBy: 360)
        guard let (r, v) = locate(p.latitude - latitude, rowStep, rows),
              let (c, u) = locate(dx, columnStep, columns) else { return nil }
        let t = values[r][c] * (1-u) + values[r][c+1] * u
        let b = values[r+1][c] * (1-u) + values[r+1][c+1] * u
        return max(-500, min(10_000, t * (1-v) + b * v))
    }

    func applying(to sites: [DutyGlobe.Station]) throws -> [DutyGlobe.Station] {
        try sites.enumerated().map { i, site in
            guard let h = heightMetres(at: site.point) else {
                throw Issue("第 \(i+1) 个目标不在高程网格内。请修改目标或移除网格。")
            }
            var point = site.point
            point.altitude = h/1000
            return DutyGlobe.Station(name: site.name, point: point)
        }
    }
}

extension DutyImagingElevation {
    enum Visibility: String, Sendable {
        case clear = "采样未见遮挡"
        case blocked = "采样发现遮挡"
        case partial = "网格范围不足"
        case below = "低于地平线"
        case unresolved = "采样不足"
    }
    struct Sample: Sendable {
        let distance, ground, line: Double
    }
    struct Profile: Sendable {
        let visibility, sunlight: Visibility
        let samples: [Sample]
        let firstContact: Double?
        let evaluated: Int
    }

    /// Probe the WGS84 ray in ECEF, not a straight line in latitude/longitude.
    /// Stop only after exceeding the highest possible valid height (10 km) on
    /// an ascending ray. A local grid cannot establish absence beyond its edge.
    func profile(target: DutyGlobe.Point, geometry g: DutyImaging.Geometry) -> Profile {
        let start = target.ecef
        let sun = DutyGlobe.sun(at:g.instant).normal
        var samples = [Sample]()
        var contact: Double?
        var evaluated = 0
        func trace(_ direction: SIMD3<Double>, record: Bool) -> Visibility {
            let length = sqrt((direction * direction).sum())
            guard length.isFinite, length > 0 else { return .unresolved }
            let ray = direction/length, observer = DutyGlobeAccess.Observer(target)
            let vertical = (observer.up*ray).sum()
            guard vertical >= -1e-10 else { return .below }
            let east = abs((observer.east*ray).sum()), north = abs((observer.north*ray).sum())
            let dx = abs(columnStep)*cos(target.latitude*DutyGlobe.radians)*111.0
            let dy = abs(rowStep)*110.0
            guard dx > 1e-9, dy > 1e-9 else { return .unresolved }
            let step = min(0.25,dx/max(1e-9,east)/3,dy/max(1e-9,north)/3)
            guard step > 1e-8 else { return .unresolved }
            var blocked = false, status = Visibility.unresolved
            var raw = [Sample]()
            if record { raw.append(.init(distance:0,ground:1000*target.altitude,line:1000*target.altitude)) }
            for i in 1...4096 {
                if i % 64 == 0 && Task.isCancelled { break }
                let slant = Double(i)*step
                let pt = DutyGlobeOEM.State.geodetic(start + ray*slant)
                guard let ground = heightMetres(at:pt) else { status = .partial; break }
                let line = pt.altitude*1000, horizontal = slant*hypot(east,north)
                if record {
                    raw.append(.init(distance:horizontal,ground:ground,line:line))
                    evaluated = i
                }
                if ground > line + 1e-4 {
                    blocked = true
                    if record, contact == nil { contact = horizontal }
                }
                if line > 10_000 {
                    status = .clear
                    break
                }
            }
            if record {
                let strideBy = max(1,Int(ceil(Double(raw.count)/96)))
                // Preserve the lowest clearance in each interval, including a
                // narrow ridge the display would miss by picking every nth point.
                samples.append(raw[0])
                for i in stride(from:1,to:raw.count,by:strideBy) {
                    if let minPoint = raw[i..<min(i+strideBy,raw.count)].min(by:{ a,b in
                        (a.line-a.ground) < (b.line-b.ground)
                    }) { samples.append(minPoint) }
                }
                if let last = raw.last, samples.last?.distance != last.distance { samples.append(last) }
            }
            return blocked ? .blocked : status
        }
        let visible = trace(g.satellite.ecef-start,record:true)
        let illumination = trace(SIMD3(sun.z,sun.x,sun.y),record:false)
        return Profile(visibility:visible,sunlight:illumination,samples:samples,
                       firstContact:contact,evaluated:evaluated)
    }
}
