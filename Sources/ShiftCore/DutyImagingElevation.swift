import Foundation

/// A small local EPSG:4979 grid of sampling *nodes*. Elevations are WGS84
/// ellipsoidal metres. No datum conversion, terrain masking or extrapolation.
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

    init(data: Data) throws {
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
