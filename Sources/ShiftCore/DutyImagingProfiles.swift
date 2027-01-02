import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// User-selected polyline. Distances are WGS84 inverse geodesic kilometres.
/// Sampling is bounded and explicitly distinguished from continuous line coverage.
struct DutyImagingRoute: Sendable {
    let vertices: [DutyGlobe.Station]
    let step: Double
    let chainage: [Double]
    let targets: [DutyGlobe.Station]
    let kilometres: Double

    init(_ vertices: [DutyGlobe.Station], step: Double) throws {
        typealias Point = DutyGlobe.Point
        guard (2...64).contains(vertices.count), vertices.allSatisfy({ DutyImagingRegion.valid($0.point) }),
              (0.01...100).contains(step) else {
            throw DutyImaging.Issue("线路需要 2–64 个有效点，采样间距为 0.01–100 km。")
        }
        var sampled = [vertices[0].point], distances = [0.0], offset = 0.0
        for (left,right) in zip(vertices,vertices.dropFirst()) {
            let a = left.point, b = right.point
            let leg = DutySurfaceSurvey.leg(a,b)
            guard leg.distance > 0.00001, leg.distance <= 500, !leg.approximate else {
                throw DutyImaging.Issue("请去除相邻重复点，每段不超过 500 km。")
            }
            let count = max(1,Int(ceil(leg.distance/step)))
            guard sampled.count + count <= 64 else {
                throw DutyImaging.Issue("采样点超过 64 个，请增大间距或分段查询。")
            }
            let angle = acos(min(1,max(-1,a.normal.dot(b.normal))))
            for i in 1...count {
                let f = Double(i)/Double(count)
                if i == count { sampled.append(b) }
                else {
                    // Short spherical interpolation for sampling only. No longitude
                    // interpolation through Greenwich for a route crossing ±180°.
                    let normal = angle < 1e-7
                        ? a.normal*(1-f) + b.normal*f
                        : a.normal*sin(angle*(1-f)) + b.normal*sin(angle*f)
                    sampled.append(normal.coordinate(altitude:a.altitude+(b.altitude-a.altitude)*f))
                }
                distances.append(offset + f*leg.distance)
            }
            offset += leg.distance
        }
        self.step = step
        self.vertices = vertices
        self.kilometres = offset
        self.chainage = distances
        let points = sampled.enumerated().map { i,p in
            DutyGlobe.Station(name:String(format:"里程点 %02d · %.3f km",i+1,distances[i]),point:p)
        }
        self.targets = points
    }
}

/// Independently supplied payload orientation in Earth-fixed axes. Supports
/// measured optical-axis vectors or scalar-last active quaternions mapping the
/// instrument frame (+Z optical axis) into ECEF. No attitude is synthesized.
struct DutyImagingAttitude: Sendable {
    typealias V = SIMD3<Double>
    typealias Issue = DutyImaging.Issue
    struct Sample: Sendable {
        let time: Date
        let axis: V
        var rotation: SIMD4<Double>?
    }
    struct Check: Sendable {
        let offset: Double
        let inside: Bool?
        let gap: Double
        let intersection: DutyGlobe.Point?
        let missKM: Double?
    }
    let records: [String:[Sample]]
    let count: Int
    static let maxBytes = 4*1024*1024
    static let vectorHeader = "satellite,utc,ecef_x,ecef_y,ecef_z"
    static let rotationHeader = "satellite,utc,sensor_to_ecef_qx,qy,qz,qw"

    let fileDigest: String?
    init(_ data: Data) throws {
#if canImport(CryptoKit)
        fileDigest = data.count <= Self.maxBytes ? SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() : nil
#else
        fileDigest = nil
#endif
        guard data.count <= Self.maxBytes, let text = String(data:data,encoding:.utf8) else {
            throw Issue("光轴文件需为 UTF-8 CSV，最多 4 MB。")
        }
        let lines = text.drop(while:{ $0 == "\u{feff}" }).split(maxSplits:40_001,whereSeparator:\.isNewline)
        guard (2...40_001).contains(lines.count), let head = lines.first?.trimmingCharacters(in:.whitespaces),
              head == Self.rotationHeader || head == Self.vectorHeader else {
            throw Issue("请核对光轴列名与参考系，最多 40,000 条记录。")
        }
        let rotation = head == Self.rotationHeader
        var parser = DutySTK.Time()
        var result = [String:[Sample]]()
        for (i,line) in lines.dropFirst().enumerated() {
            if i % 128 == 0 { try Task.checkCancellation() }
            let issue = Issue("光轴第 \(i+2) 行无效。需与列表一致的卫星名称、UTC 时间及单位向量或单位四元数。")
            guard line.utf8.count <= 512 else { throw issue }
            let cells = line.split(separator:",",omittingEmptySubsequences:false)
                .map { $0.trimmingCharacters(in:.whitespaces) }
            guard cells.count == (rotation ? 6 : 5), !cells[0].isEmpty, cells[0].count <= 128,
                  let date = parser.parse(cells[1]), let x = Double(cells[2]),
                  let y = Double(cells[3]), let z = Double(cells[4]) else { throw issue }
            let axis: V
            var quaternion: SIMD4<Double>?
            if rotation {
                guard let w = Double(cells[5]) else { throw issue }
                let n2 = x*x+y*y+z*z+w*w
                guard abs(n2-1) < 0.001 else { throw issue }
                let q = SIMD4(x,y,z,w)/sqrt(n2)
                axis = Self.axes(q).value
                quaternion = q
            } else {
                let n = sqrt(x*x+y*y+z*z)
                guard abs(n-1) < 0.001 else { throw issue }
                axis = V(x,y,z)/n
            }
            result[cells[0],default:[]].append(Sample(time:date,axis:axis,rotation:quaternion))
        }
        for key in Array(result.keys) {
            let sorted = result[key]!.sorted { $0.time < $1.time }
            for (a,b) in zip(sorted,sorted.dropFirst()) where a.time == b.time {
                throw Issue("同一卫星在同一时刻有多条姿态记录。")
            }
            result[key] = sorted
        }
        records = result
        count = lines.count-1
    }

    // Active sensor-to-ECEF rotation, scalar last. +Z is the optical axis.
    // The sensor's +X direction is preserved separately for line projection.
    private static func axes(_ q: SIMD4<Double>) -> (value: V, across: V) {
        let x = q.x, y = q.y, z = q.z, w = q.w
        return (V(2*(x*z+w*y),2*(y*z-w*x),1-2*(x*x+y*y)),
                V(1-2*(y*y+z*z),2*(x*y+w*z),2*(x*z-w*y)))
    }

    func axis(_ name: String, at date: Date) -> (value: V, gap: Double)? {
        orientation(name,at:date).map { ($0.value,$0.gap) }
    }

    /// SLERP on the original rotation, or on the unit sphere for axis-only
    /// records. No extrapolation, ambiguous half-turn or gap over 10 s.
    func orientation(_ name: String, at date: Date) -> (value: V, across: V?, gap: Double)? {
        guard let list = records[name], !list.isEmpty else { return nil }
        var low = 0, high = list.count
        while low < high {
            let mid = (low+high)/2
            if list[mid].time < date { low = mid+1 } else { high = mid }
        }
        guard low < list.count else { return nil }
        let b = list[low]
        if b.time == date { return (b.axis,b.rotation.map { Self.axes($0).across },0) }
        guard low > 0 else { return nil }
        let a = list[low-1], dt = b.time.timeIntervalSince(a.time)
        guard dt > 0, dt <= 10 else { return nil }
        let u = date.timeIntervalSince(a.time)/dt
        if let q = a.rotation, let r = b.rotation {
            let dot = (q*r).sum()
            guard abs(dot) > 1e-8 else { return nil }
            let theta = acos(min(1,abs(dot)))
            let end = dot < 0 ? -r : r
            let mixed: SIMD4<Double>
            if theta < 1e-8 { mixed = (1-u)*q + u*end }
            else { mixed = sin((1-u)*theta)*q + sin(u*theta)*end }
            let frame = Self.axes(mixed/sqrt((mixed*mixed).sum()))
            return (frame.value,frame.across,dt)
        }
        let angle = acos(min(1,max(-1,(a.axis*b.axis).sum())))
        guard angle < Double.pi - 1e-7 else { return nil }
        let axis: V
        if angle < 1e-8 { axis = (1-u)*a.axis + u*b.axis }
        else { axis = sin((1-u)*angle)*a.axis + sin(u*angle)*b.axis }
        return (axis/sqrt((axis*axis).sum()),nil,dt)
    }

    func check(_ row: DutyImaging.Candidate) -> Check? {
        guard let measurement = axis(row.track,at:row.instant) else { return nil }
        let origin = row.best.satellite.ecef
        let r = row.target.point.ecef-origin
        let direction = r/sqrt((r*r).sum())
        let v = measurement.value
        let difference = direction-v
        let angle = 2*asin(min(1,sqrt((difference*difference).sum())/2)) / DutyGlobe.radians
        let point = DutyImagingSwath.intersect(origin:origin,ray:v,height:row.target.point.altitude)
        // A pushbroom instrument has no known along-track field in this model.
        let frame = row.sensor?.scanSeconds == nil ? row.sensor?.halfAngle : nil
        let inside = frame.map { angle <= $0 }
        return Check(offset:angle,inside:inside,gap:measurement.gap,intersection:point,
                     missKM:point.map { DutySurfaceSurvey.leg($0,row.target.point).distance })
    }
}
