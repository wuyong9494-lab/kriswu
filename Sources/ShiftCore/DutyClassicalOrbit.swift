import Foundation

/// Osculating Keplerian elements or a Cartesian initial state. GP mean elements always use SGP4.
enum DutyClassicalOrbit {
    private enum Problem: String, LocalizedError {
        case name = "卫星名称须为 1 至 64 个可见字符。"
        case epoch = "请使用有效的 UTC 历元，24 小时推演须在 1583 至 9999 年内。"
        case elements = "半长轴须为正数，椭圆轨道偏心率须大于或等于 0 且小于 1。"
        case angles = "倾角应在 0° 至 180° 之间，升交点赤经、近地点幅角和近点角应在 0° 至 360° 之间。"
        case height = "请核对半长轴和偏心率。近地点半径须比地球赤道半径至少大 80 千米，轨道高度不得超过 50,000 千米。"
        case convergence = "轨道计算未收敛，请核对根数。"
        var errorDescription: String? { rawValue }
    }

    static func track(name: String, epoch: Date, semiMajorKM a: Double, eccentricity e: Double,
                      inclination: Double, raan: Double, argument: Double, anomaly: Double,
                      meanAnomaly: Bool, plan: DutyPrecision.Plan = .init()) throws -> DutyGlobe.Track {
        try Task.checkCancellation()
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...64).contains(label.count), label.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Problem.name
        }
        // Earliest UTC epoch 1583-01-01, with the last sample before 10000-01-01.
        guard (-12_212_553_600.0..<253_402_214_400.0).contains(epoch.timeIntervalSince1970) else {
            throw Problem.epoch
        }
        guard a.isFinite, a > 0, (0..<1).contains(e) else { throw Problem.elements }
        guard (0...180).contains(inclination), [raan, argument, anomaly].allSatisfy({ (0...360).contains($0) }) else {
            throw Problem.angles
        }
        let radius = DutyGlobe.Point.wgs84A
        guard a * (1 - e) >= radius + 80, a * (1 + e) <= radius + 50_000 else { throw Problem.height }

        let rad = DutyGlobe.radians
        let i = inclination * rad, node = raan * rad, w = argument * rad
        let ascending = SIMD3(cos(node), sin(node), 0)
        let transverse = SIMD3(-sin(node) * cos(i), cos(node) * cos(i), sin(i))
        // Perifocal basis, well-defined also for circular and equatorial inputs.
        let p = ascending * cos(w) + transverse * sin(w)
        let q = transverse * cos(w) - ascending * sin(w)
        let beta = sqrt(1 - e * e)
        let angle = anomaly * rad
        let initialE = atan2(beta * sin(angle), e + cos(angle))
        let initialM = meanAnomaly ? angle : initialE - e * sin(initialE)
        let motion = sqrt(plan.mu / (a * a * a))

        try plan.validate(at: epoch)
        let native: @Sendable (Date) throws -> DutyGlobeOEM.State = { date in
            let eccentric = try eccentricAnomaly(mean: initialM + motion * date.timeIntervalSince(epoch), e: e)
            let c = cos(eccentric), s = sin(eccentric)
            let position = (p * (c - e) + q * (beta * s)) * a
            let velocity = (q * (beta * c) - p * s) * (a * motion / (1 - e * c))
            return .init(segment: 0, position: position, velocity: velocity)
        }
        if plan.model != .kepler {
            return try DutyPrecision.integrate(name: label, epoch: epoch, initial: native(epoch),
                                               plan: plan, input: "六根数")
        }
        let at: @Sendable (Date) -> DutyGlobeOEM.State? = { date in
            guard let state = try? native(date) else { return nil }
            return plan.frame.fixed(state, at: date, table: plan.orientation)
        }
        var samples: [DutyGlobe.Sample] = []
        samples.reserveCapacity(120 * plan.hours + 1)
        for seconds in stride(from: 0, through: plan.hours * 3600, by: 30) {
            if seconds % 900 == 0 { try Task.checkCancellation() }
            let date = epoch.addingTimeInterval(Double(seconds))
            guard let state = at(date) else { throw Problem.convergence }
            let point = DutyGlobeOEM.State.geodetic(state.position)
            guard point.altitude <= 50_000 + 1e-8 else { throw Problem.height }
            samples.append(.init(date: date, point: point, state: state))
        }
        try Task.checkCancellation()
        return .init(name: label, samples: samples,
                     precision: plan.info(epoch: epoch, input: "六根数", analytic: true), directState: at)
    }

    static func track(name: String, epoch: Date, positionKM p: SIMD3<Double>,
                      velocityKMPS v: SIMD3<Double>, plan: DutyPrecision.Plan) throws -> DutyGlobe.Track {
        try Task.checkCancellation()
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...64).contains(label.count), label.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Problem.name
        }
        guard (-12_212_553_600.0..<253_402_214_400.0).contains(epoch.timeIntervalSince1970) else {
            throw Problem.epoch
        }
        try plan.validate(at: epoch)
        let r = sqrt((p*p).sum()), v2 = (v*v).sum()
        guard (6_430...56_400).contains(r), v2 > 0, v2 < 2 * plan.mu/r else {
            throw DutyGlobeCSV.Problem("请核对地心惯性系状态，位置用 km，速度用 km/s，仅支持地球椭圆轨道。")
        }
        let a = 1 / (2/r - v2/plan.mu)
        let eccentricity = (p * (v2 - plan.mu/r) - v * (p*v).sum()) / plan.mu
        let e = sqrt((eccentricity*eccentricity).sum())
        guard a * (1-e) >= DutyGlobe.Point.wgs84A + 80, a * (1+e) <= DutyGlobe.Point.wgs84A + 50_000 else {
            throw Problem.height
        }
        let initial = DutyGlobeOEM.State(segment: 0, position: p, velocity: v)
        return try DutyPrecision.integrate(name: label, epoch: epoch, initial: initial, plan: plan, input: "状态向量")
    }

    private static func eccentricAnomaly(mean: Double, e: Double) throws -> Double {
        let m = mean.remainder(dividingBy: 2 * .pi)
        var x = m + e * sin(m)
        for _ in 0..<16 {
            let step = (x - e * sin(x) - m) / (1 - e * cos(x))
            x -= step
            if abs(step) < 1e-13 { return x }
        }
        throw Problem.convergence
    }

    /// TEME to approximate ECEF with the IAU 1982 GMST expression. UTC stands in for UT1,
    /// with no polar motion or length-of-day correction. Inputs are km and km/s.
    static func earthFixed(position: SIMD3<Double>, velocity: SIMD3<Double>, at date: Date) -> DutyGlobeOEM.State {
        let elapsed = date.timeIntervalSince1970 - 946_728_000 // 2000-01-01 12:00 UTC
        let t = elapsed / (86_400 * 36_525)
        // Reduce whole solar rotations before adding the fractional sidereal rotation.
        let seconds = 67_310.54841 + elapsed.remainder(dividingBy: 86_400)
            + t * (8_640_184.812866 + t * (0.093104 - 0.0000062 * t))
        let theta = seconds.remainder(dividingBy: 86_400) * (.pi / 43_200)
        let c = cos(theta), s = sin(theta)
        func rotate(_ v: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(c * v.x + s * v.y, c * v.y - s * v.x, v.z)
        }
        let r = rotate(position)
        let omega = 7.29211514670698e-5
        let v = rotate(velocity) - SIMD3(-omega * r.y, omega * r.x, 0)
        return .init(segment: 0, position: r, velocity: v)
    }
}
