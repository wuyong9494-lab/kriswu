import Foundation

/// A bounded visualization of the imported EPSG:4979 grid. Keep the full grid
/// for line-of-sight analysis. Only the local 3D mesh is decimated.
struct DutyWorldTerrain: Sendable {
    typealias Point = DutyGlobe.Point
    let id = UUID()
    let grid: DutyImagingElevation
    let perimeter: [Point]
    let center: Point
    let low, high: Double
    let vertices: [SIMD3<Float>]
    let heights: [Float]
    let triangles: [Int32]
    let subsampled: Bool

    init(grid: DutyImagingElevation) throws {
        self.grid = grid
        let rows = grid.rows, cols = grid.columns
        func indexes(_ count: Int) -> [Int] {
            let n = min(count - 1, 128)
            return (0...n).map { $0 * (count-1) / n }
        }
        let lines = indexes(rows), steps = indexes(cols)
        subsampled = lines.count < rows || steps.count < cols
        let invalid = DutyImaging.Issue("网格节点不足，无法展示地形。")
        func point(_ r: Int, _ c: Int) throws -> Point {
            guard let p = grid.node(row:r, column:c) else { throw invalid }
            return p
        }
        let start = try point(0,0), end = try point(rows-1,cols-1)
        var mid = Point(latitude: (start.latitude + end.latitude)/2,
                        longitude: (start.longitude + (end.longitude - start.longitude).remainder(dividingBy:360)/2).remainder(dividingBy:360))
        guard let h = grid.heightMetres(at:mid) else { throw invalid }
        mid.altitude = h/1000
        center = mid
        var loop = [Point]()
        for col in steps.dropLast() { loop.append(try point(0,col)) }
        for row in lines.dropLast() { loop.append(try point(row,cols-1)) }
        for col in steps.reversed().dropLast() { loop.append(try point(rows-1,col)) }
        for row in lines.reversed().dropLast() { loop.append(try point(row,0)) }
        loop.append(start)
        perimeter = loop
        let lat = mid.latitude*DutyGlobe.radians, lon = mid.longitude*DutyGlobe.radians
        let east = SIMD3(-sin(lon),cos(lon),0.0)
        let north = SIMD3(-sin(lat)*cos(lon),-sin(lat)*sin(lon),cos(lat))
        let up = SIMD3(cos(lat)*cos(lon),cos(lat)*sin(lon),sin(lat))
        let origin = mid.ecef
        var positions = [SIMD3<Double>](), values = [Double]()
        var scale = 0.0
        for row in lines {
            try Task.checkCancellation()
            for col in steps {
                let p = try point(row,col)
                let delta = p.ecef - origin
                positions.append(SIMD3((east*delta).sum(),(up*delta).sum(),-(north*delta).sum()))
                values.append(p.altitude*1000)
                scale = max(scale, sqrt((delta*delta).sum()))
            }
        }
        guard scale.isFinite, scale > 0, let bottom = values.min(), let top = values.max() else { throw invalid }
        low = bottom
        high = top
        heights = values.map { Float(($0 - bottom)/max(1,top-bottom)) }
        vertices = positions.map { SIMD3<Float>($0/scale) }
        var indices = [Int32]()
        let stride = steps.count
        let forward = (start.latitude < end.latitude) == ((end.longitude-start.longitude).remainder(dividingBy:360) > 0)
        for row in 0..<(lines.count-1) {
            for col in 0..<(stride-1) {
                let a = Int32(row*stride+col), b = a+1, c = a+Int32(stride), d = c+1
                indices += forward ? [a,b,c, b,d,c] : [a,c,b, b,c,d]
            }
        }
        triangles = indices
    }
}
