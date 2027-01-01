import Foundation

extension DutyPrecision {
    enum Model: String, CaseIterable, Sendable {
        case kepler = "二体"
        case j2 = "J2"
        case zonal = "J2–J4"
        case harmonics = "静态重力场"
    }

    /// Extension point for an authorized, local force provider. The app does not
    /// install one. Evaluation is in the declared inertial frame, km and km/s.
    /// A missing result terminates propagation, never silently becoming zero.
    struct ExternalForce: Sendable {
        enum Component: String, CaseIterable, Sendable {
            case thirdBody = "日月引力"
            case drag = "大气阻力"
            case pressure = "太阳光压"
            case tides = "潮汐"
            case thrust = "连续推力"
        }
        let components: Set<Component>
        let frame: Frame
        let validUTC: ClosedRange<Date>
        let accelerationKMPS2: @Sendable (Date, SIMD3<Double>, SIMD3<Double>) -> SIMD3<Double>?
    }

    /// TEME axes are held fixed for the one-day osculating model. For numerical
    /// work prefer GCRF/EME2000 with the time-dependent Earth rotation supplied.
    struct Plan: Sendable {
        var model: Model = .kepler
        var frame: Frame = .teme
        var orientation: Table?
        var gravity: Gravity?
        var hours: Int = 24
        var external: ExternalForce?
        var mu: Double { model == .harmonics ? gravity?.mu ?? 398_600.4418 : 398_600.4418 }

        func validate(at epoch: Date) throws {
            guard (1...24).contains(hours) else { throw DutyGlobeCSV.Problem("推演时间需在 1 至 24 小时内。") }
            try frame.check(orientation, from: epoch, to: epoch.addingTimeInterval(Double(hours * 3600)))
            if let external {
                guard model != .kepler, frame == external.frame, !external.components.isEmpty,
                      external.validUTC.contains(epoch),
                      external.validUTC.contains(epoch.addingTimeInterval(Double(hours * 3600))) else {
                    throw DutyGlobeCSV.Problem("请核对外力模型的惯性系、有效期和数值推演设置。")
                }
            }
            if model == .harmonics {
                guard gravity != nil else { throw DutyGlobeCSV.Problem("请先导入 ICGEM 静态重力场文件。") }
                guard orientation != nil, frame != .teme else {
                    throw DutyGlobeCSV.Problem("静态重力场需使用 GCRF 或 EME2000 并导入地球定向表。")
                }
            }
        }

        func info(epoch: Date, input: String, analytic: Bool) -> Info {
            let earth = frame.description(orientation)
            let correction = orientation == nil ? "UT1≈UTC" : "EOP"
            let force = model == .harmonics ? gravity?.summary ?? model.rawValue : model.rawValue
            var notes = [String]()
            if frame == .teme { notes.append("推演中按历元的近似 TEME 惯性轴处理。") }
            if let gravity, model == .harmonics, gravity.originalDegree > gravity.degree {
                notes.append("原场 \(gravity.originalDegree) 阶，截断到 \(gravity.degree) 阶。")
            }
            if let external {
                let components = ExternalForce.Component.allCases.filter { external.components.contains($0) }
                notes.append("外力接口已提供：" + components.map(\.rawValue).joined(separator: "、"))
            } else {
                notes.append("未计日月引力、大气阻力、太阳光压、潮汐与机动。")
            }
            let method = analytic ? "开普勒解析解" : "自适应 Dormand–Prince 5(4) · 七次 Hermite"
            return Info(label: "\(input) · \(model.rawValue) · \(correction)", epoch: epoch,
                        frame: frame.rawValue, earthOrientation: earth,
                        method: "\(force) · \(method) · GM \(mu) km³/s²", notes: notes)
        }
    }

    private typealias V = SIMD3<Double>
    private typealias State = DutyGlobeOEM.State

    /// The three terrestrial images of the inertial basis, with their derivatives.
    /// Cubic dense rotations over 120 s keep tesseral terms tied to Earth between
    /// expensive celestial transforms. Central attraction always uses inertial r.
    private struct Basis {
        let x, y, z: State

        init(_ plan: Plan, at date: Date) throws {
            func column(_ vector: V) throws -> State {
                let unit = State(segment: 0, position: vector, velocity: .zero)
                guard let result = plan.frame.fixed(unit, at: date, table: plan.orientation) else {
                    throw DutyGlobeCSV.Problem("地球定向表未覆盖推演时段。")
                }
                return result
            }
            x = try column(V(1,0,0))
            y = try column(V(0,1,0))
            z = try column(V(0,0,1))
        }
    }

    // J2, J3 and J4 are the unnormalized zonal terms of EGM96, using a
    // WGS84 reference radius for this reduced model. The full ICGEM branch
    // instead uses the exact radius, GM and normalized terms of the user's file.
    static func zonal(at p: SIMD3<Double>, axis: SIMD3<Double>, withHigherTerms: Bool) -> SIMD3<Double> {
        let r = sqrt((p*p).sum()), n = p / r
        let s = (axis*n).sum(), q = s*s, a = 6378.137 / r
        var radial = 1.5 * 1.08262668355315e-3 * (5*q-1)
        var axial = -3 * 1.08262668355315e-3 * s
        if withHigherTerms {
            let j3 = -2.53265648533224e-6 * a
            let j4 = -1.619621591367e-6 * a * a
            radial += 2.5 * j3 * s * (7*q-3) + 1.875 * j4 * (21*q*q - 14*q + 1)
            axial -= 1.5 * j3 * (5*q-1) + 2.5 * j4 * s * (7*q-3)
        }
        return (n * radial + axis * axial) * (398_600.4418 * a * a / (r*r))
    }

    /// Integrate inertial r and v together. Adaptive local truncation tolerances
    /// bound numerical error only; they say nothing about the input orbit's quality.
    static func integrate(name: String, epoch: Date, initial: DutyGlobeOEM.State,
                          plan: Plan, input: String) throws -> DutyGlobe.Track {
        typealias Phase = SIMD8<Double>
        typealias Problem = DutyGlobeCSV.Problem
        try plan.validate(at: epoch)
        func phase(_ p: V, _ v: V) -> Phase { Phase(p.x,p.y,p.z, v.x,v.y,v.z, 0,0) }
        func position(_ z: Phase) -> V { V(z[0],z[1],z[2]) }
        func velocity(_ z: Phase) -> V { V(z[3],z[4],z[5]) }

        let mu = plan.mu
        var t = 0.0, h = 15.0, state = phase(initial.position, initial.velocity)
        let grid = 120, total = plan.hours * 3600
        let needsBasis = plan.model != .kepler && (plan.frame != .teme || plan.orientation != nil)
        var from: Basis?, to: Basis?
        var origin = 0.0
        func rate(_ time: Double, _ z: Phase) throws -> Phase {
            let p = position(z), r2 = (p*p).sum()
            var a = p * (-mu / (r2 * sqrt(r2)))
            if let from, let to {
                let span = Double(grid), u = (time - origin) / span
                let x = from.x.hermite(to: to.x, fraction: u, span: span).position
                let y = from.y.hermite(to: to.y, fraction: u, span: span).position
                let z = from.z.hermite(to: to.z, fraction: u, span: span).position
                if plan.model == .harmonics, let field = plan.gravity {
                    let fixed = x * p.x + y * p.y + z * p.z
                    let g = field.perturbation(at: fixed)
                    a += V((x*g).sum(), (y*g).sum(), (z*g).sum())
                } else {
                    a += zonal(at: p, axis: V(x.z,y.z,z.z), withHigherTerms: plan.model == .zonal)
                }
            } else if plan.model != .kepler {
                a += zonal(at: p, axis: V(0,0,1), withHigherTerms: plan.model == .zonal)
            }
            if let external = plan.external {
                let instant = epoch.addingTimeInterval(time)
                guard external.validUTC.contains(instant),
                      let body = external.accelerationKMPS2(instant,p,velocity(z)),
                      (body*body).sum().isFinite else {
                    throw Problem("外力输入缺失或超出有效范围，推演已停止。")
                }
                a += body
            }
            return phase(velocity(z),a)
        }

        func blend(_ a: Phase, _ weightA: Double, _ b: Phase, _ weightB: Double) -> Phase {
            a * weightA + b * weightB
        }

        var samples = [DutyGlobe.Sample](), nativeNodes = [DutyGlobe.Sample]()
        samples.reserveCapacity(total/30+1)
        nativeNodes.reserveCapacity(total/30+1)
        var iterations = 0
        for second in stride(from: 0, through: total, by: 30) {
            try Task.checkCancellation()
            if needsBasis, second % grid == 30 {
                origin = Double(second-30)
                if let to { from = to } else { from = try Basis(plan, at: epoch) }
                to = try Basis(plan, at: epoch.addingTimeInterval(origin + Double(grid)))
            }
            let target = Double(second)
            while t < target {
                iterations += 1
                guard iterations <= 80_000, h.isFinite, h > 1e-6 else {
                    throw Problem("数值积分未收敛，请核对初始状态与所选力模型。")
                }
                let step = min(h, target-t)
                // Dormand–Prince 5(4), embedded fourth order for local error.
                let k1 = try rate(t, state) * step
                var y = state + k1 * (1.0/5.0)
                let k2 = try rate(t + step/5, y) * step
                y = state + blend(k1, 3.0/40, k2, 9.0/40)
                let k3 = try rate(t + step*3/10, y) * step
                y = state + blend(k1, 44.0/45, k2, -56.0/15)
                y += k3 * (32.0/9)
                let k4 = try rate(t + step*4/5, y) * step
                y = state + blend(k1, 19372.0/6561, k2, -25360.0/2187)
                y += blend(k3, 64448.0/6561, k4, -212.0/729)
                let k5 = try rate(t + step*8/9, y) * step
                y = state + blend(k1, 9017.0/3168, k2, -355.0/33)
                y += blend(k3, 46732.0/5247, k4, 49.0/176)
                y -= k5 * (5103.0/18656)
                let k6 = try rate(t + step, y) * step
                y = state + blend(k1, 35.0/384, k3, 500.0/1113)
                y += blend(k4, 125.0/192, k5, -2187.0/6784)
                y += k6 * (11.0/84)
                let k7 = try rate(t + step, y) * step
                var diff = blend(k1, 71.0/57600, k3, -71.0/16695)
                diff += blend(k4, 71.0/1920, k5, -17253.0/339200)
                diff += blend(k6, 22.0/525, k7, -1.0/40)
                let dp = position(diff), dv = velocity(diff)
                let error = max(sqrt((dp*dp).sum()) / 1e-9, sqrt((dv*dv).sum()) / 1e-12)
                guard error.isFinite else { throw Problem("数值轨道超出计算范围。") }
                if error <= 1 {
                    state = y
                    t = step == target-t ? target : t + step
                }
                h = min(30, step * max(0.2, min(4, 0.9 * pow(max(error, 1e-14), -0.2))))
            }
            let date = epoch.addingTimeInterval(target)
            let native = State(segment: 0, position: position(state), velocity: velocity(state))
            guard let fixed = plan.frame.fixed(native, at: date, table: plan.orientation) else {
                throw Problem("地球定向表未覆盖推演时段。")
            }
            let point = State.geodetic(fixed.position)
            guard (80...50_000).contains(point.altitude) else {
                throw Problem("轨道高度超出 80 至 50,000 千米范围，已停止推演。")
            }
            samples.append(.init(date: date, point: point, state: fixed))
            // TEME velocity convention uses nominal Earth spin rather than the
            // derivative of GMST82. Interpolate in inertial space before rotation.
            nativeNodes.append(.init(date: date, point: point, state: native))
        }
        let raw = DutyGlobe.Track(name: name, samples: nativeNodes)
        let info = plan.info(epoch: epoch, input: input, analytic: false)
        return .init(name: name, samples: samples, precision: info, directState: { date in
            guard let state = raw.hermite(at: date, upper: raw.index(at: date), degree: 7) else { return nil }
            return plan.frame.fixed(state, at: date, table: plan.orientation)
        })
    }
}
