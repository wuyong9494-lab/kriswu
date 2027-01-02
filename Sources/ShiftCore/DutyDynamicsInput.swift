import Foundation

/// Authorized local forcing for a single satellite and one propagation interval.
/// Body ephemerides are geometric Earth-centred states. No apparent ephemerides,
/// implicit planetary approximations, fallback densities or default areas.
struct DutyDynamicsInput: Sendable {
    typealias V = SIMD3<Double>
    typealias Problem = DutyGlobeCSV.Problem
    typealias State = DutyGlobeOEM.State
    static let limit = 8 * 1024 * 1024
    private static let sunGM = 132_712_440_041.27942  // km³/s² (DE440)
    private static let moonGM = 4_902.800118
    private static let au = 149_597_870.7
    private static let nominalSunRadius = 695_700.0

    private struct InputRow: Decodable {
        let utc: String
        let sun_km, sun_km_s, moon_km, moon_km_s: [Double]?
        let density_kg_m3, height_km, scale_height_km: Double?
    }
    private struct File: Decodable {
        let source, object, frame: String
        let third_body: Bool
        let mass_kg, drag_area_m2, cd, srp_area_m2, cr: Double?
        let density_source: String?
        let rows: [InputRow]
    }
    private struct Ballistic: Sendable {
        let factor: Double
        let description: String
    }
    private struct Row: Sendable {
        let t: Date
        let sun, moon: State?
        let logDensity, referenceHeight, scaleHeight: Double?
    }
    let object: String
    let source: String
    let frame: DutyPrecision.Frame
    let thirdBody: Bool
    private let drag: Ballistic?
    private let pressure: Ballistic?
    private let rows: [Row]
    var first: Date { rows[0].t }
    var last: Date { rows[rows.count-1].t }
    var count: Int { rows.count }
    var title: String {
        var terms: [String] = []
        if thirdBody { terms.append("日月引力") }
        if pressure != nil { terms.append("太阳光压") }
        if drag != nil { terms.append("阻力") }
        return terms.joined(separator: " · ")
    }
    var notes: [String] {
        var lines = [title + " · " + source]
        if thirdBody { lines.append("日月星历按地心几何位置速度插值，采用 DE440 引力常数。") }
        if let pressure { lines.append(pressure.description + "，球形地球遮光，含半影。") }
        if let drag { lines.append(drag.description + "。按共转大气及所给密度剖面估计，不含风场。") }
        lines.append("未计潮汐与机动。")
        return lines
    }

    func validate(for name: String, frame selected: DutyPrecision.Frame, epoch: Date, duration: Int) throws {
        guard object == name else { throw Problem("外力文件中的卫星名称与输入不一致，请核对后重试。") }
        guard selected == frame else { throw Problem("外力文件的惯性系与轨道不一致。") }
        guard first <= epoch, last >= epoch.addingTimeInterval(Double(duration)) else {
            throw Problem("外力文件缺少完整时段，已停止推演。请更换文件或缩短时长。")
        }
    }

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= limit, let file = try? JSONDecoder().decode(File.self, from: data),
              (2...20_000).contains(file.rows.count) else {
            throw Problem("请导入 8 MB 以内的外力 JSON，含 2 至 20000 个时刻。")
        }
        func valid(_ text: String, _ maximum: Int) -> Bool {
            !text.trimmingCharacters(in: .whitespaces).isEmpty && text.count <= maximum &&
            text.rangeOfCharacter(from: .controlCharacters) == nil
        }
        guard valid(file.source,120), valid(file.object,64),
              let frame = DutyPrecision.Frame(rawValue: file.frame), frame != .teme else {
            throw Problem("需注明数据来源、卫星名称和地心惯性系 GCRF 或 EME2000。")
        }
        let drag: Ballistic?
        let pressure: Ballistic?
        if file.drag_area_m2 != nil || file.cd != nil || file.density_source != nil {
            guard let m = file.mass_kg, (0.001...1e7).contains(m),
                  let a = file.drag_area_m2, a > 0, a <= 1e6,
                  let cd = file.cd, (0.01...10).contains(cd),
                  let model = file.density_source, valid(model,120) else {
                throw Problem("阻力需明确给出密度来源、质量、迎风面积和阻力系数。")
            }
            drag = .init(factor: cd*a/m,description: "\(model) · \(m) kg · \(a) m² · Cd \(cd)")
        } else { drag = nil }
        if file.srp_area_m2 != nil || file.cr != nil {
            guard let m = file.mass_kg, (0.001...1e7).contains(m),
                  let a = file.srp_area_m2, a > 0, a <= 1e6,
                  let cr = file.cr, cr > 0, cr <= 2 else {
                throw Problem("球形光压模型需质量、受光面积和 0 至 2 的正反射系数。")
            }
            pressure = .init(factor: cr*a/m, description:"球形光压 · \(m) kg · \(a) m² · Cr \(cr)")
        } else { pressure = nil }
        guard file.third_body || drag != nil || pressure != nil else {
            throw Problem("外力文件至少需启用一项模型。")
        }
        var time = DutyGlobeCSV.UTCParser(), result = [Row]()
        func state(_ p: [Double]?, _ v: [Double]?, sun: Bool, required: Bool) throws -> State? {
            if !required && p == nil && v == nil { return nil }
            let invalid = Problem("日月状态需分别提供三维地心位置 km 和速度 km/s，请核对单位与数量级。")
            guard let p, let v, p.count == 3, v.count == 3 else { throw invalid }
            let r = V(p[0],p[1],p[2]), velocity = V(v[0],v[1],v[2])
            let range: ClosedRange<Double> = sun ? 140_000_000...160_000_000 : 340_000...430_000
            let speed: ClosedRange<Double> = sun ? 25...35 : 0.75...1.3
            guard range.contains(length(r)), speed.contains(length(velocity)) else { throw invalid }
            return State(segment: 0,position:r,velocity:velocity)
        }
        for (i,record) in file.rows.enumerated() {
            if i.isMultiple(of:128) { try Task.checkCancellation() }
            guard record.utc.hasSuffix("Z"), let date = time.oemDate(record.utc) else {
                throw Problem("外力第 \(i+1) 个时刻需为 UTC，以 Z 结尾。")
            }
            let s = try state(record.sun_km,record.sun_km_s,sun:true,required:file.third_body || pressure != nil)
            let m = try state(record.moon_km,record.moon_km_s,sun:false,required:file.third_body)
            if let previous = result.last {
                let dt = date.timeIntervalSince(previous.t)
                guard dt >= 1, dt <= (drag == nil ? 3600 : 300) else {
                    throw Problem("时刻须递增，日月状态间隔 1 至 3600 秒，含密度时最多 300 秒。")
                }
                if let a = previous.sun, let s { try consistent(a,s,dt) }
                if let a = previous.moon, let m { try consistent(a,m,dt) }
            }
            var rho: Double?
            if drag != nil {
                guard let density = record.density_kg_m3, (1e-25...1e-3).contains(density),
                      let h = record.height_km, (80...2000).contains(h),
                      let scale = record.scale_height_km, (1...1000).contains(scale) else {
                    throw Problem("第 \(i+1) 个时刻的密度、参考椭球高或标高缺失或超出范围。")
                }
                rho = log(density)
            } else if record.density_kg_m3 != nil || record.height_km != nil || record.scale_height_km != nil {
                throw Problem("含密度数据，请同时填写阻力参数与密度来源。")
            }
            result.append(.init(t:date,sun:s,moon:m,logDensity:rho,referenceHeight:record.height_km,scaleHeight:record.scale_height_km))
        }
        return Self(object:file.object,source:file.source,frame:frame,thirdBody:file.third_body,
                    drag:drag,pressure:pressure,rows:result)
    }

    private static func consistent(_ a: State, _ b: State, _ dt: Double) throws {
        // Reject gross frame/scale errors and discontinuities without fitting any states.
        let observed = (b.position - a.position) / dt
        let expected = (a.velocity + b.velocity) * 0.5
        guard length(observed - expected) < 0.01 else {
            throw Problem("天体星历相邻时刻的位置和速度不一致，请核对坐标系和时间。")
        }
    }
    private static func length(_ vector: V) -> Double { sqrt((vector*vector).sum()) }

    /// Geocentric differential acceleration; the indirect term is mandatory.
    static func thirdBodyAcceleration(_ p: V, body: V, mu: Double) -> V {
        let r = body - p
        let d = length(r), b = length(body)
        return r * (mu / (d*d*d)) - body * (mu / (b*b*b))
    }

    /// Visible fraction of a uniformly bright solar disc. The eclipse model
    /// neglects refraction and uses the WGS84 equatorial radius for the Earth.
    static func sunlight(at p: V, sun: V) -> Double {
        let r = length(p), s = sun - p, d = length(s)
        let e = asin(min(1,DutyGlobe.Point.wgs84A / r))
        let a = asin(min(1,nominalSunRadius / d))
        let axis = acos(min(1,max(-1, -(p*s).sum() / (r*d))))
        if axis >= a+e { return 1 }
        if axis <= abs(e-a) { return e >= a ? 0 : max(0,1 - e*e/(a*a)) }
        let l = axis*axis, x = a*a, y = e*e
        let first = x * acos(max(-1,min(1,(l+x-y)/(2*axis*a))))
        let second = y * acos(max(-1,min(1,(l+y-x)/(2*axis*e))))
        let product = (a+e-axis)*(axis+a-e)*(axis+e-a)*(axis+a+e)
        let covered = first + second - 0.5 * sqrt(max(0,product))
        return min(1,max(0,1-covered / (.pi*x)))
    }

    func acceleration(at date: Date, position p: V, velocity v: V, pole: V, spin: Double) throws -> V {
        guard first <= date, date <= last else { throw Problem("外力时段越界，已停止推演。") }
        var lo = 0, hi = rows.count-1
        while hi-lo > 1 {
            let mid = (lo+hi)/2
            if rows[mid].t > date { hi = mid } else { lo = mid }
        }
        let left = rows[lo], right = rows[hi]
        let dt = right.t.timeIntervalSince(left.t)
        let fraction = date.timeIntervalSince(left.t) / dt
        var a = V.zero
        if thirdBody || pressure != nil {
            guard let l = left.sun, let r = right.sun else { throw Problem("太阳状态缺失。") }
            let sun = l.hermite(to:r,fraction:fraction,span:dt).position
            if thirdBody {
                guard let lm = left.moon, let rm = right.moon else { throw Problem("月球状态缺失。") }
                let moon = lm.hermite(to:rm,fraction:fraction,span:dt).position
                a += Self.thirdBodyAcceleration(p,body:sun,mu:Self.sunGM)
                a += Self.thirdBodyAcceleration(p,body:moon,mu:Self.moonGM)
            }
            if let pressure {
                let away = p-sun, d = Self.length(away), q = Self.au / d
                let scale = 4.56e-9 * pressure.factor * q * q * Self.sunlight(at:p,sun:sun)
                a += away * (scale / d)
            }
        }
        if let drag {
            func interpolate(_ x: Double?, _ y: Double?) throws -> Double {
                guard let x, let y else { throw Problem("密度数据缺测，已停止推演。") }
                return x + fraction*(y-x)
            }
            let height = try interpolate(left.referenceHeight,right.referenceHeight)
            let scale = try interpolate(left.scaleHeight,right.scaleHeight)
            let z = (p*pole).sum()
            let equator = sqrt(max(0, (p*p).sum()-z*z))
            let altitude = State.geodetic(V(equator,0,z)).altitude
            guard abs(altitude - height) <= scale else {
                throw Problem("轨道高度已偏离提供的密度剖面超过一个标高，需更新外力文件。")
            }
            let density = exp(try interpolate(left.logDensity,right.logDensity) - (altitude-height)/scale)
            let omega = pole * spin
            let flow = V(omega.y*p.z-omega.z*p.y,omega.z*p.x-omega.x*p.z,omega.x*p.y-omega.y*p.x)
            let relative = v-flow
            // km/s → m/s, quadratic drag in SI, then m/s² → km/s².
            a -= relative * (500 * density * drag.factor * Self.length(relative))
        }
        guard Self.length(a).isFinite else { throw Problem("外力计算超出范围，已停止推演。") }
        return a
    }
}
