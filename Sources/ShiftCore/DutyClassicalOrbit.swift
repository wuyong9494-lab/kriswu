import Foundation

/// Osculating two-body elements in a TEME-like frame (equator of date, mean equinox).
/// The orbital basis is held fixed over a single day. No drag, J2 or other perturbations.
enum DutyClassicalOrbit {
    private static let mu = 398_600.4418 // WGS84 gravitational parameter, km³/s²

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
                      meanAnomaly: Bool) throws -> DutyGlobe.Track {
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
        let motion = sqrt(mu / (a * a * a))

        var samples: [DutyGlobe.Sample] = []
        samples.reserveCapacity(2_881)
        for seconds in stride(from: 0, through: 86_400, by: 30) {
            if seconds % 900 == 0 { try Task.checkCancellation() }
            let date = epoch.addingTimeInterval(Double(seconds))
            let eccentric = try eccentricAnomaly(mean: initialM + motion * Double(seconds), e: e)
            let c = cos(eccentric), s = sin(eccentric)
            let position = (p * (c - e) + q * (beta * s)) * a
            let velocity = (q * (beta * c) - p * s) * (a * motion / (1 - e * c))
            let state = earthFixed(position: position, velocity: velocity, at: date)
            let point = DutyGlobeOEM.State.geodetic(state.position)
            // Geodetic height can exceed the equatorial-radius estimate at high latitudes.
            guard point.altitude <= 50_000 + 1e-8 else { throw Problem.height }
            samples.append(.init(date: date, point: point, state: state))
        }
        try Task.checkCancellation()
        return .init(name: label, samples: samples)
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
