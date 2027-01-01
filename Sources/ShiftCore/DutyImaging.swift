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

        var rollText: String {
            guard abs(roll) >= 0.05 else { return "无侧摆 0.0°" }
            return (roll > 0 ? "右摆 " : "左摆 ") + String(format: "%.1f°", abs(roll))
        }

        var pitchText: String {
            guard abs(pitch) >= 0.05 else { return "0.0°" }
            return (pitch > 0 ? "前视 " : "后视 ") + String(format: "%.1f°", abs(pitch))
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
        guard let p = track.position(at: date), p.altitude > target.altitude,
              (-90...90).contains(target.latitude), (-180...180).contains(target.longitude),
              (-0.5...10).contains(target.altitude) else { return nil }
        let coordinate = p.ecef
        let eye = DutyGlobeAccess.Observer(target)
        let look = eye.look(at: coordinate)
        guard look.elevation >= -1e-8, look.rangeKM.isFinite, look.rangeKM > 0 else { return nil }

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
        let motion = (after.ecef - before.ecef) / right.timeIntervalSince(left)
        let down = -DutyGlobeAccess.Observer(p).up
        guard let transverse = unit(cross(down, motion)) else { return nil }
        let forward = cross(transverse, down)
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
                        sunAzimuth: horizon < 1e-10 ? nil : azimuth)
    }

    struct Candidate: Identifiable, Sendable {
        let window: Window
        let best: Geometry
        /// Optional coverage at this instant for a user-defined ideal circular view cone.
        let footprint: UInt64?
        var id: Window.ID { window.id }
        var target: Station { window.station }
        var track: String { window.track }
        var instant: Date { best.instant }
    }

    struct Report: Sendable {
        let candidates: [Candidate]
        let passes, rejectedByRoll, rejectedBySun, indeterminate: Int
        let missing, partial: [String]
        let region: DutyImagingRegion?
        let cone: Double?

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
                case .area:
                    let l = a.footprint?.nonzeroBitCount ?? 0, r = b.footprint?.nonzeroBitCount ?? 0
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

    /// One representative instant per contiguous geometric line-of-sight pass.
    /// Minimise off-nadir instead of choosing minimum roll alone, which can have
    /// a large along-track angle. Include clipped endpoints and the elevation peak.
    private static func best(_ window: Window, track: Track) throws -> Geometry? {
        let start = window.start
        let duration = window.end.timeIntervalSince(start)
        let n = min(90, max(6, Int(ceil(duration / 30))))
        let dt = duration / Double(n)
        var optimum: Geometry?
        func trial(_ t: Date) -> Double {
            guard let g = geometry(track: track, target: window.station.point, at: t) else { return .infinity }
            if g.offNadir < (optimum?.offNadir ?? .infinity) { optimum = g }
            return g.offNadir
        }
        _ = trial(window.peak)
        for i in 0...n {
            _ = trial(i == n ? window.end : start.addingTimeInterval(dt * Double(i)))
        }
        guard let center = optimum?.instant else { return nil }
        var a = max(center.addingTimeInterval(-dt), start), b = min(center.addingTimeInterval(dt), window.end)
        for _ in 0..<40 {
            try Task.checkCancellation()
            let third = b.timeIntervalSince(a) / 3
            if third < 0.0001 { break }
            let l = a.addingTimeInterval(third), r = b.addingTimeInterval(-third)
            if trial(l) < trial(r) { b = r } else { a = l }
        }
        return optimum
    }

    static func solve(tracks: [Track], targets: [Station], interval: ClosedRange<Date>,
                      maxRoll: Double, minSun: Double = -90, region: DutyImagingRegion? = nil,
                      cone: Double? = nil) throws -> Report {
        try Task.checkCancellation()
        guard (0...90).contains(maxRoll), (-90...90).contains(minSun) else { throw Issue("角度超出范围。") }
        guard !tracks.isEmpty, Set(tracks.map(\.name)).count == tracks.count else { throw Issue("请选择名称唯一的卫星。") }
        let sites = region.map { [$0.center] } ?? targets
        guard !sites.isEmpty, sites.count <= 64, Set(sites.map(\.name)).count == sites.count else {
            throw Issue("请提供 1 至 64 个名称不同的目标点。")
        }
        if let cone, region == nil || !(0.01...30).contains(cone) { throw Issue("请核对区域和视场半角。") }
        let days = interval.upperBound.timeIntervalSince(interval.lowerBound) / 86_400
        guard days > 0, days <= 7 else { throw Issue("时段应大于零且不超过 7 天。") }
        guard Double(tracks.count * sites.count) * days <= 1_000 else {
            throw Issue("本次计算量较大，请缩短时段或分组查询。")
        }
        let passes = try DutyGlobeAccess.solve(tracks: tracks, stations: sites, interval: interval, minimum: 0)
        let index = Dictionary(uniqueKeysWithValues: tracks.map { ($0.name, $0) })
        var output = [Candidate]()
        var roll = 0, light = 0, uncertain = 0
        for window in passes.windows {
            try Task.checkCancellation()
            guard let track = index[window.track], let geometry = try best(window, track: track) else {
                uncertain += 1
                continue
            }
            guard abs(geometry.roll) <= maxRoll + 1e-8 else { roll += 1; continue }
            guard geometry.sunElevation >= minSun else { light += 1; continue }
            let mask = cone.flatMap { region?.footprint(at: geometry.satellite, halfAngle: $0) }
            output.append(Candidate(window: window, best: geometry, footprint: mask))
        }
        return Report(candidates: Order.time.ordered(output), passes: passes.windows.count,
                      rejectedByRoll: roll, rejectedBySun: light, indeterminate: uncertain,
                      missing: passes.unavailable, partial: passes.partial, region: region, cone: cone)
    }
}
