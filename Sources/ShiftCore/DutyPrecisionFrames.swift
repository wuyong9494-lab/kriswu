import Foundation

extension DutyPrecision {
    enum Frame: String, CaseIterable, Sendable {
        case teme = "TEME"
        case gcrf = "GCRF"
        case eme2000 = "EME2000"

        func check(_ table: Table?, from start: Date, to end: Date) throws {
            try table?.verify(from: start, to: end)
            if self != .teme {
                guard table != nil else {
                    throw DutyGlobeCSV.Problem("\(rawValue) 转地固系需要同一时段的地球定向表。")
                }
                guard start.timeIntervalSince1970 >= 788_918_400, end.timeIntervalSince1970 < 2_556_144_000 else {
                    throw DutyGlobeCSV.Problem("当前截断章动模型仅用于 1995 至 2050 年。")
                }
            }
        }

        func description(_ table: Table?) -> String {
            guard let table else { return "GMST82 · UT1≈UTC · 未校正极移" }
            let transform = self == .teme ? "GMST82" : "IAU 2006 + 2000B 截断"
            return "\(transform) · \(table.summary) · \(table.label)"
                + (self != .teme && table.inferredLeap ? " · 闰秒表至 2017" : "")
                + (self != .teme && table.missingPole ? " · 部分天极偏移缺测" : "")
        }

        /// Geocentric P/V in km and km/s, converted to the rotating terrestrial frame.
        /// TEME follows Vallado's GMST82 convention. Celestial frames use the CIO chain.
        func fixed(_ input: DutyGlobeOEM.State, at date: Date, table: Table?) -> DutyGlobeOEM.State? {
            let eop = table?.value(at: date)
            guard table == nil || eop != nil else { return nil }
            let ut = date.timeIntervalSince1970 - 946_728_000 + (eop?.dut1 ?? 0)
            let centuries = ut / 3_155_760_000
            var p = input.position, v = input.velocity
            var spin = Matrix(), polar = Matrix()
            if self == .teme {
                let sidereal = 67_310.54841 + ut.remainder(dividingBy: 86_400)
                    + centuries * (8_640_184.812866 + centuries * (0.093104 - 0.0000062 * centuries))
                spin.z(sidereal.remainder(dividingBy: 86_400) * (.pi / 43_200))
            } else {
                guard let eop else { return nil }
                if self == .eme2000 {
                    p = Matrix.unbias.apply(p)
                    v = Matrix.unbias.apply(v)
                }
                let tt = (date.timeIntervalSince1970 - 946_728_000 + Double(eop.leap) + 32.184) / 3_155_760_000
                let cio = Matrix.celestial(tt, eop)
                // Celestial pole motion contributes to the derivative of an inertial state.
                let h = 0.5 / 3_155_760_000
                let rate = Matrix.celestial(tt+h, eop).apply(p) - Matrix.celestial(tt-h, eop).apply(p)
                p = cio.apply(p)
                v = cio.apply(v) + rate
                let fraction = ut.remainder(dividingBy: 86400) / 86400
                spin.z(2 * .pi * (0.7790572732640 + fraction + 0.00273781191135448 * (ut / 86400)))
                polar.z(-47e-6 * tt * Matrix.arc)
            }
            if let eop {
                polar.y(-eop.xp * Matrix.arc)
                polar.x(-eop.yp * Matrix.arc)
            }
            p = spin.apply(p)
            let omega = 7.29211514670698e-5 * (1 - (eop?.lod ?? 0) / 86_400_000)
            v = spin.apply(v) + SIMD3(omega * p.y, -omega * p.x, 0)
            return .init(segment: input.segment, position: polar.apply(p), velocity: polar.apply(v))
        }
    }

    /// Passive rotations, left multiplication. Fukushima–Williams angles, fundamental
    /// arguments and series evaluation adapted from ERFA (see DutyPrecisionSeries.swift).
    private struct Matrix: Sendable {
        static let arc = Double.pi / 648000
        typealias V = SIMD3<Double>
        var a = V(1,0,0), b = V(0,1,0), c = V(0,0,1)

        func apply(_ r: V) -> V { V((a*r).sum(), (b*r).sum(), (c*r).sum()) }
        mutating func x(_ t: Double) { (b,c) = (b * cos(t) + c * sin(t), c * cos(t) - b * sin(t)) }
        mutating func y(_ t: Double) { (c,a) = (c * cos(t) + a * sin(t), a * cos(t) - c * sin(t)) }
        mutating func z(_ t: Double) { (a,b) = (a * cos(t) + b * sin(t), b * cos(t) - a * sin(t)) }

        static let unbias: Matrix = {
            let r = bpn(0, 0, 0)
            return Matrix(a: V(r.a.x,r.b.x,r.c.x), b: V(r.a.y,r.b.y,r.c.y), c: V(r.a.z,r.b.z,r.c.z))
        }()

        private static func angle(_ t: Double, _ terms: [Double]) -> Double {
            terms.reversed().reduce(0) { $0 * t + $1 }.remainder(dividingBy: 1_296_000) * arc
        }

        private static func bpn(_ t: Double, _ dpsi: Double, _ deps: Double) -> Matrix {
            var r = Matrix()
            r.z(angle(t, [-0.052928, 10.556378, 0.4932044, -0.00031238, -0.000002788, 0.0000000260]))
            r.x(angle(t, [84381.412819, -46.811016, 0.0511268, 0.00053289, -0.000000440, -0.0000000176]))
            r.z(-angle(t, [-0.041775, 5038.481484, 1.5584175, -0.00018522, -0.000026452, -0.0000000148]) - dpsi)
            r.x(-angle(t, [84381.406, -46.836769, -0.0001831, 0.00200340, -0.000000576, -0.0000000434]) - deps)
            return r
        }

        static func celestial(_ t: Double, _ eop: EOP) -> Matrix {
            var args = [
                angle(t, [485868.249036,1717915923.2178]), angle(t, [1287104.79305,129596581.0481]),
                angle(t, [335779.526232,1739527262.8478]), angle(t, [1072260.70369,1602961601.2090]),
                angle(t, [450160.398036,-6962890.5431])
            ]
            var psi = 0.0, eps = 0.0
            for row in DutyPrecision.nutationTerms.reversed() {
                var arg = 0.0
                for i in 0..<5 { arg += row[i] * args[i] }
                psi += (row[5] + row[6] * t) * sin(arg) + row[7] * cos(arg)
                eps += (row[8] + row[9] * t) * cos(arg) + row[10] * sin(arg)
            }
            let dpsi = (psi * 1e-7 - 0.000135) * arc * (1 + 0.4697e-6 - 2.7774e-6*t)
            let deps = (eps * 1e-7 + 0.000388) * arc * (1 - 2.7774e-6*t)
            let pole = bpn(t, dpsi, deps).c
            args = [
                angle(t,[485868.249036,1717915923.2178,31.8792,0.051635,-0.00024470]),
                angle(t,[1287104.793048,129596581.0481,-0.5532,0.000136,-0.00001149]),
                angle(t,[335779.526232,1739527262.8478,-12.7512,-0.001037,0.00000417]),
                angle(t,[1072260.703692,1602961601.2090,-6.3706,0.006593,-0.00003169]),
                angle(t,[450160.398036,-6962890.5431,7.4722,0.007702,-0.00005939]),
                3.176146697 + 1021.3285546211*t, 1.753470314 + 628.3075849991*t,
                (0.024381750 + 0.00000538691*t)*t
            ]
            var terms = [94e-6,3808.65e-6,-122.68e-6,-72574.11e-6,27.98e-6,15.62e-6]
            for (j, rows) in DutyPrecision.cioTerms.enumerated() {
                for row in rows.reversed() {
                    var arg = 0.0
                    for i in 0..<8 { arg += row[i] * args[i] }
                    terms[j] += row[8] * sin(arg) + row[9] * cos(arg)
                }
            }
            let s = angle(t, terms) - pole.x*pole.y/2
            let x = pole.x + (eop.dx ?? 0) * arc / 1000
            let y = pole.y + (eop.dy ?? 0) * arc / 1000
            let e = atan2(y,x)
            var r = Matrix()
            r.z(e)
            r.y(asin(hypot(x,y)))
            r.z(-(e+s))
            return r
        }
    }
}
