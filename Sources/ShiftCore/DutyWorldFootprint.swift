import Foundation

/// Instantaneous payload geometry. All ray tests are performed in kilometres
/// in ECEF before any exaggeration or projection by the map renderer.
struct DutyWorldFootprint: Sendable {
    typealias Point = DutyGlobe.Point
    typealias V = SIMD3<Double>
    enum Source: String, Sendable {
        case tracking = "目标跟踪需求"
        case fixed = "定角推扫估算"
        case rotation = "导入姿态"
        case vector = "导入光轴"
    }
    enum Limit: String, Sendable {
        case gap = "该时刻无有效姿态记录"
        case axis = "光轴未与参考面相交"
        case missing = "未提供视场半角，仅显示指向"
        case transverse = "缺少横轴，需传感器四元数"
        case limb = "视场越过地平线，边界不完整"
        case outOfScan = "当前在推扫时段外"
    }
    let requirement: DutyImaging.Geometry
    var source: Source
    var limit: Limit?
    var interval: Double?
    var center: Point?
    var path: [Point] = []
    var line = false
    var roll: Double?
    var pitch: Double?
    var offset: Double?
    var width: Double?
    var inside: Bool?
    var hasFrame: Bool { !path.isEmpty }
    var imported: Bool { source == .rotation || source == .vector }

    /// Attach the current projected detector line to both sampled sides of
    /// the nominal strip. Never mix an imported pose with the planned edges.
    /// Rendering only; area/coverage integration still uses the full swath.
    func outline(_ swath: DutyImagingSwath?) -> [Point] {
        guard source == .fixed, hasFrame, let swath, swath.scanCount >= 2,
              swath.boundary.count == 2*swath.scanCount + 30,
              requirement.instant > swath.start, requirement.instant < swath.end else { return path }
        let elapsed = requirement.instant.timeIntervalSince(swath.start)
        let fraction = elapsed/swath.end.timeIntervalSince(swath.start)
        let n = min(swath.scanCount-1,max(1,Int(ceil(fraction*Double(swath.scanCount-1)))))
        var ring = Array(swath.boundary.prefix(n))
        ring.append(contentsOf:path)
        // The last 15 samples close the initial curved detector line.
        ring.append(contentsOf:swath.boundary.suffix(n+15))
        ring.append(swath.boundary[0])
        return ring
    }

    private static func cross(_ a: V, _ b: V) -> V {
        V(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x)
    }

    static func project(_ row: DutyImaging.Candidate, track: DutyGlobe.Track, at time: Date,
                        attitude: DutyImagingAttitude? = nil) -> Self? {
        let target = row.target.point
        guard row.track == track.id,
              let aim = DutyImaging.geometry(track: track, target: target, at: time) else { return nil }
        let rad = DutyGlobe.radians
        let span = row.sensor?.scanSeconds
        let active = span.map { abs(time.timeIntervalSince(row.instant)) <= $0/2 + 1e-7 } ?? true
        let origin = aim.satellite.ecef
        let basis = aim.basis
        let required = (target.ecef-origin)/aim.range
        var view = Self(requirement: aim, source: .tracking, line: span != nil)
        let axis: V, across: V?
        if let attitude {
            view.source = attitude.records[row.track]?.first?.rotation == nil ? .vector : .rotation
            guard let input = attitude.orientation(row.track,at:time) else {
                view.limit = .gap
                return view
            }
            view.interval = input.gap
            axis = input.value
            across = input.across
        } else {
            // The original swath is a line scan at the best pass' fixed
            // local roll and pitch. Re-aiming every line at the target
            // would collapse the strip to a single scene.
            let fixed = span != nil && active
            view.source = fixed ? .fixed : .tracking
            let roll = (fixed ? row.best.roll : aim.roll)*rad
            let pitch = (fixed ? row.best.pitch : aim.pitch)*rad
            across = cos(roll)*basis.right - sin(roll)*basis.down
            let down = sin(roll)*basis.right + cos(roll)*basis.down
            axis = sin(pitch)*basis.forward + cos(pitch)*down
        }
        let d = axis-required
        view.offset = 2*asin(min(1,sqrt((d*d).sum())/2))/rad
        let forward = (axis*basis.forward).sum(), right = (axis*basis.right).sum()
        let down = (axis*basis.down).sum()
        if hypot(right,down) > 1e-10 { view.roll = atan2(right,down)/rad }
        view.pitch = atan2(forward,hypot(right,down))/rad
        func strike(_ ray: V) -> Point? {
            DutyImagingSwath.intersect(origin:origin,ray:ray,height:target.altitude)
        }
        view.center = strike(axis)
        guard view.center != nil else { view.limit = .axis; return view }
        guard active else { view.limit = .outOfScan; return view }
        guard let angle = row.sensor?.halfAngle, (0.01...30).contains(angle) else {
            view.limit = .missing
            return view
        }
        let half = angle*rad
        var path: [Point] = []
        if view.line {
            // An optical-axis vector alone cannot determine a detector row.
            guard let across else { view.limit = .transverse; return view }
            for i in -8...8 {
                guard let edge = strike(axis+across*tan(Double(i)*half/8)) else {
                    view.limit = .limb
                    return view
                }
                path.append(edge)
            }
            view.width = DutySurfaceSurvey.leg(path[0],path[16]).distance
        } else {
            view.inside = view.offset.map { $0 <= angle }
            // Circular symmetry allows an arbitrary orthogonal basis for
            // vector-only inputs; it does not supply a camera roll.
            let side = across ?? cross(axis,abs(axis.z) < 0.9 ? V(0,0,1) : V(1,0,0))
            let u = side/sqrt((side*side).sum()), v = cross(u,axis)
            for i in 0..<64 {
                let phase = Double(i)*Double.pi/32
                let ray = axis+tan(half)*(cos(phase)*u+sin(phase)*v)
                guard let edge = strike(ray) else { view.limit = .limb; return view }
                path.append(edge)
            }
            path.append(path[0])
            if across != nil { view.width = DutySurfaceSurvey.leg(path[0],path[32]).distance }
        }
        view.path = path
        return view
    }
}
