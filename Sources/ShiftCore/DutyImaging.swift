import Foundation

/// Offline viewing geometry, independent of antenna elevation, instrument commands
/// and mission plans. Lengths are kilometres, angles are in degrees.
enum DutyImaging {
    typealias Station = DutyGlobe.Station
    typealias Track = DutyGlobe.Track
    typealias Point = DutyGlobe.Point
    typealias Window = DutyGlobeAccess.Window
    typealias V = SIMD3<Double>

    struct Geometry: Sendable {
        let instant: Date
        let satellite: Point
        let roll, pitch, offNadir, incidence, range: Double
        let sunElevation: Double
        let sunAzimuth: Double?
        let direction: String
        let basis: Basis

        var rollText: String {
            guard abs(roll) >= 0.0005 else { return "无侧摆 0.000°" }
            return (roll > 0 ? "右摆 " : "左摆 ") + String(format: "%.3f°", abs(roll))
        }

        var pitchText: String {
            guard abs(pitch) >= 0.0005 else { return "0.000°" }
            return (pitch > 0 ? "前视 " : "后视 ") + String(format: "%.3f°", abs(pitch))
        }
    }

    private static func cross(_ a: V, _ b: V) -> V {
        V(a.y*b.z - a.z*b.y, a.z*b.x - a.x*b.z, a.x*b.y - a.y*b.x)
    }

    private static func unit(_ v: V) -> V? {
        let n = sqrt((v*v).sum())
        return n.isFinite && n > 1e-10 ? v / n : nil
    }

    /// Earth-fixed local frame: +Z down (opposite the ellipsoid normal),
    /// +X along the projected motion, +Y = Z × X to the right.
    /// The look vector is (sin pitch, cos pitch sin roll, cos pitch cos roll).
    /// This is a pointing *requirement*, not a measured attitude or sensor solution.
    static func geometry(track: Track, target: Point, at date: Date) -> Geometry? {
        let state = track.state(at: date)
        guard let p = state.map({ DutyGlobeOEM.State.geodetic($0.position) }) ?? track.position(at: date),
              p.altitude > target.altitude,
              (-90...90).contains(target.latitude), (-180...180).contains(target.longitude),
              (-0.5...10).contains(target.altitude) else { return nil }
        let coordinate = state?.position ?? p.ecef
        let eye = DutyGlobeAccess.Observer(target)
        let look = eye.look(at: coordinate)
        guard look.elevation >= -1e-8, look.rangeKM.isFinite, look.rangeKM > 0 else { return nil }

        guard let basis = basis(p, track, date, velocity: state?.velocity) else { return nil }
        let transverse = basis.right, down = basis.down, forward = basis.forward
        let los = eye.origin - coordinate
        let x = (los*forward).sum(), y = (los*transverse).sum(), z = (los*down).sum()
        guard z > 0 else { return nil }

        let normal = DutyGlobe.sun(at: date).normal
        let sun = V(normal.z, normal.x, normal.y)
        let east = (sun*eye.east).sum(), north = (sun*eye.north).sum()
        let horizon = hypot(east, north)
        let r = DutyGlobe.radians
        let azimuth = (atan2(east, north) / r + 360).truncatingRemainder(dividingBy: 360)
        return Geometry(instant: date, satellite: p, roll: atan2(y, z) / r,
                        pitch: atan2(x, hypot(y, z)) / r, offNadir: atan2(hypot(x, y), z) / r,
                        incidence: 90 - look.elevation, range: look.rangeKM,
                        sunElevation: atan2((sun*eye.up).sum(), horizon) / r,
                        sunAzimuth: horizon < 1e-10 ? nil : azimuth,
                        direction: basis.direction, basis: basis)
    }

    struct Basis: Sendable {
        let forward, right, down: V
        let direction: String
    }

    private static func sampledVelocity(_ track: Track, at date: Date) -> V? {
        // Clamp differencing to adjacent, interpolable segments. A missing side
        // permits a one-sided estimate at a segment boundary, never a gap crossing.
        var left = date.addingTimeInterval(-0.1)
        var right = date.addingTimeInterval(0.1)
        if track.simulation == nil {
            let i = track.index(at: date)
            guard i < track.samples.count else { return nil }
            let exact = track.samples[i].date == date
            let high = exact ? i + 1 : i
            if i == 0 || !track.samples[i-1].canInterpolate(to: track.samples[i]) {
                left = date
            } else {
                left = max(left, track.samples[i-1].date)
            }
            if high >= track.samples.count || !track.samples[high-1].canInterpolate(to: track.samples[high]) {
                right = date
            } else {
                right = min(right, track.samples[high].date)
            }
        }
        guard left < right, let before = track.position(at: left), let after = track.position(at: right) else { return nil }
        return (after.ecef - before.ecef) / right.timeIntervalSince(left)
    }

    static func basis(_ p: Point, _ track: Track, _ date: Date, velocity: V? = nil) -> Basis? {
        guard let motion = velocity ?? track.state(at: date)?.velocity ?? sampledVelocity(track, at: date) else { return nil }
        let down = -DutyGlobeAccess.Observer(p).up
        guard let transverse = unit(cross(down, motion)) else { return nil }
        let forward = cross(transverse, down)
        let north = (forward * DutyGlobeAccess.Observer(p).north).sum()
        let direction = abs(north) < 1e-8 ? "平行纬线" : north > 0 ? "升轨" : "降轨"
        return Basis(forward: forward, right: transverse, down: down, direction: direction)
    }

    struct Candidate: Identifiable, Sendable {
        // One pass can yield multiple disjoint opportunities.
        let pass: Window
        let window: Window
        let sensor: Sensor?
        var swath: DutyImagingSwath?
        var groundSampleM: Double? { sensor?.groundSample(at: best) }
        var duration: Double { window.end.timeIntervalSince(window.start) }
        let best: Geometry
        /// Optional coverage at this instant for a user-defined ideal circular view cone.
        let footprint: UInt64?
        var id: Window.ID { window.id }
        var target: Station { window.station }
        var track: String { window.track }
        var instant: Date { best.instant }
        var terrain: DutyImagingElevation.Profile?
        var pointing: DutyImagingAttitude.Check?
        var groundSpeed: Double?
        var width: Double? { swath?.width }
        var estimatedAreaKM2: Double? {
            guard let swath else { return nil }
            let projection = DutyImagingCoverage.Projection(reference:target.point)
            guard projection.supports(swath.boundary) else { return nil }
            let outline = swath.boundary.map(projection.project)
            var result = 0.0
            for i in outline.indices {
                let x = outline[i], y = outline[(i+1)%outline.count]
                result += x.x*y.y-y.x*x.y
            }
            return abs(result)/2
        }
    }

    struct Report: Sendable {
        let candidates: [Candidate]
        let trackNames: [String]
        let targets: [Station]
        var targetNames: [String] { targets.map(\.name) }
        let interval: ClosedRange<Date>
        let limits: Limits
        let combined: DutyImagingCoverage?
        let rejectedByPitch, rejectedByTime, rejectedBySensor: Int
        let passes, rejectedByRoll, rejectedBySun, indeterminate: Int
        let missing, partial: [String]
        let region: DutyImagingRegion?
        let cone: Double?
        let usedElevationGrid: Bool
        var route: DutyImagingRoute?
        var hasPointing = false
        var attitude: DutyImagingAttitude?
        var elevation: DutyImagingElevation?

        var coverage: (union: UInt64, overlap: UInt64) {
            var union: UInt64 = 0, repeatHits: UInt64 = 0
            for row in candidates {
                guard let mask = row.footprint else { continue }
                repeatHits |= union & mask
                union |= mask
            }
            return (union, repeatHits)
        }
    }

    enum Order: String, CaseIterable {
        case time = "时间"
        case roll = "最小侧摆"
        case light = "太阳高度"
        case name = "卫星名称"
        case balance = "综合"
        case area = "覆盖"
        case span = "最长窗口"
        func ordered(_ rows: [Candidate]) -> [Candidate] {
            rows.sorted { a, b in
                switch self {
                case .time: break
                case .roll:
                    let l = abs(a.best.roll), r = abs(b.best.roll)
                    if l != r { return l < r }
                case .light:
                    if a.best.sunElevation != b.best.sunElevation { return a.best.sunElevation > b.best.sunElevation }
                case .name:
                    if a.track != b.track { return a.track.localizedStandardCompare(b.track) == .orderedAscending }
                case .balance:
                    let l = a.best.sunElevation - a.best.offNadir
                    let r = b.best.sunElevation - b.best.offNadir
                    if l != r { return l > r }
                case .span:
                    if a.duration != b.duration { return a.duration > b.duration }
                case .area:
                    let l = a.swath?.coveragePercent ?? -1, r = b.swath?.coveragePercent ?? -1
                    if l != r { return l > r }
                }
                return (a.instant, a.track, a.target.name) < (b.instant, b.track, b.target.name)
            }
        }
    }

    struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// Compatibility entry for existing symmetric geometric queries.
    static func solve(tracks: [Track], targets: [Station], interval: ClosedRange<Date>,
                      maxRoll: Double, minSun: Double = -90, region: DutyImagingRegion? = nil,
                      cone: Double? = nil) throws -> Report {
        guard cone == nil || region != nil else { throw Issue("请核对区域和视场半角。") }
        let limits = Limits(left: maxRoll, right: maxRoll, pitch: 90, sun: minSun)
        return try solve(tracks: tracks, targets: targets, interval: interval, limits: limits,
                         region: region, sharedSensor: cone.map { Sensor(halfAngle: $0) })
    }

    static func solve(tracks: [Track], targets: [Station], interval: ClosedRange<Date>, limits: Limits,
                      region: DutyImagingRegion? = nil, sharedSensor: Sensor? = nil,
                      sensors: [String: Sensor] = [:], elevation: DutyImagingElevation? = nil,
                      route: DutyImagingRoute? = nil, attitude: DutyImagingAttitude? = nil) throws -> Report {
        try Task.checkCancellation()
        try limits.validate()
        try sharedSensor?.validate()
        for sensor in sensors.values { try sensor.validate() }
        guard !tracks.isEmpty, Set(tracks.map(\.name)).count == tracks.count else { throw Issue("请选择名称唯一的卫星。") }
        guard region == nil || elevation == nil else { throw Issue("高程网格仅可用于单点和多点。区域需统一椭球高。") }
        guard region == nil || route == nil else { throw Issue("请分别进行线路与区域分析。") }
        if let attitude, !tracks.contains(where:{ attitude.records[$0.name] != nil }) {
            throw Issue("光轴记录中的卫星名称均未匹配，请核对参与计算的卫星。")
        }
        let requested = route?.targets ?? targets
        let sites = try elevation?.applying(to: requested) ?? region.map { [$0.center] } ?? requested
        guard !sites.isEmpty, sites.count <= 64, Set(sites.map(\.name)).count == sites.count else {
            throw Issue("请提供 1 至 64 个名称不同的目标点。")
        }
        let days = interval.upperBound.timeIntervalSince(interval.lowerBound) / 86_400
        guard days > 0, days <= 7 else { throw Issue("时段应大于零且不超过 7 天。") }
        guard Double(tracks.count * sites.count) * days <= 1_000 else {
            throw Issue("本次计算量较大，请缩短时段或分组查询。")
        }
        let passes = try DutyGlobeAccess.solve(tracks: tracks, stations: sites, interval: interval, minimum: 0)
        let index = Dictionary(uniqueKeysWithValues: tracks.map { ($0.name, $0) })
        var output = [Candidate]()
        var failures: [Rejection: Int] = [:]
        for pass in passes.windows {
            try Task.checkCancellation()
            guard let track = index[pass.track] else { continue }
            let sensor = sensors[track.id] ?? sharedSensor
            let solver = Solver(pass: pass, track: track, limits: limits, sensor: sensor)
            do {
                output += try solver.candidates(region)
            } catch let reason as Rejection {
                failures[reason, default: 0] += 1
            }
            guard output.count <= 10_000 else { throw Issue("窗口数量过多，请缩短时段或分组查询。") }
        }
        output = Order.time.ordered(output)
        for i in output.indices {
            try Task.checkCancellation()
            let row = output[i], date = row.instant
            if let orbit = index[row.track] {
                let a = max(date.addingTimeInterval(-0.05),row.pass.start)
                let b = min(date.addingTimeInterval(0.05),row.pass.end)
                if b.timeIntervalSince(a) > 1e-4, let p = orbit.position(at:a), let q = orbit.position(at:b) {
                    output[i].groundSpeed = DutySurfaceSurvey.leg(p,q).distance/b.timeIntervalSince(a)
                }
            }
            output[i].terrain = elevation?.profile(target:row.target.point,geometry:row.best)
            output[i].pointing = attitude?.check(row)
        }
        var combined: DutyImagingCoverage?
        if let region, output.contains(where: { $0.swath != nil }) {
            combined = try DutyImagingCoverage.analyze(region: region, rows: &output)
        }
        return Report(candidates: output, trackNames: tracks.map(\.name), targets: sites,
                      interval: interval, limits: limits, combined: combined,
                      rejectedByPitch: failures[.pitch, default: 0], rejectedByTime: failures[.duration, default: 0],
                      rejectedBySensor: failures[.sensor, default: 0], passes: passes.windows.count,
                      rejectedByRoll: failures[.roll, default: 0], rejectedBySun: failures[.sun, default: 0],
                      indeterminate: failures[.unknown, default: 0], missing: passes.unavailable, partial: passes.partial,
                      region: region, cone: sharedSensor?.halfAngle, usedElevationGrid: elevation != nil,
                      route:route,hasPointing:attitude != nil,attitude:attitude,elevation:elevation)
    }
}
