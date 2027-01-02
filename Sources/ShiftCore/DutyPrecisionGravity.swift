import Foundation

extension DutyPrecision {
    /// Static, fully normalized ICGEM coefficients. The model file stays in memory.
    /// Preserve the file's GM, reference radius and tide system. Omit time-varying
    /// models explicitly rather than ignoring their gfct/trnd/asin/acos records.
    struct Gravity: Sendable {
        typealias Problem = DutyGlobeCSV.Problem
        static let byteLimit = 16 * 1024 * 1024
        // (2n+1)!! remains representable to n = 71 in Double without scaling.
        // Truncate before conversion, including the normalization factorial.
        static let maximumDegree = 70
        let name: String
        private(set) var degree: Int
        private(set) var order: Int
        let originalDegree: Int
        let mu: Double
        let radius: Double
        let tide: String
        private let cs: [SIMD2<Double>]

        var available: Int { min(originalDegree, Self.maximumDegree) }
        var summary: String { "\(name) · \(degree)×\(order) · \(tide)" }

        func selecting(degree: Int, order: Int) throws -> Self {
            guard (2...available).contains(degree), (0...degree).contains(order) else {
                throw Problem("请核对重力场的阶次与文件覆盖。")
            }
            var selected = self
            selected.degree = degree
            selected.order = order
            return selected
        }

        private static func index(_ n: Int, _ m: Int) -> Int { n * (n+1) / 2 + m }

        static func parse(_ data: Data) throws -> Self {
            guard data.count <= byteLimit, let text = String(data: data, encoding: .utf8) else {
                throw Problem("请选择不超过 16 MB 的 ICGEM 静态重力场文本。")
            }
            var values = [String: String]()
            var reading = false
            var terms = [Int: SIMD2<Double>]()
            var original = 0, degree = 0
            let keys: Set<String> = ["product_type","modelname","earth_gravity_constant","radius","max_degree","norm","tide_system"]
            func number(_ s: String) -> Double? {
                Double(s.uppercased().replacingOccurrences(of: "D", with: "E"))
            }
            let lines = text.split(maxSplits: 200_000, whereSeparator: \.isNewline)
            guard lines.count <= 200_000 else { throw Problem("请裁剪重力场到所需阶次。") }
            for (i, line) in lines.enumerated() {
                if i % 512 == 0 { try Task.checkCancellation() }
                let error = Problem("请核对 ICGEM 列、归一化单位与系数。", line: i+1)
                guard line.utf8.count <= 2048 else { throw error }
                let fields = line.split(maxSplits: 5, whereSeparator: \.isWhitespace).map(String.init)
                guard let key = fields.first, !key.hasPrefix("#") else { continue }
                if !reading {
                    if key == "end_of_head" {
                        guard values["product_type"] == "gravity_field", values["norm"] == "fully_normalized",
                              let n = values["max_degree"].flatMap(Int.init), (2...5000).contains(n) else {
                            throw Problem("请使用 fully_normalized、至少二阶的地球重力场。")
                        }
                        original = n
                        degree = min(n, maximumDegree)
                        reading = true
                    } else if keys.contains(key) {
                        guard values[key] == nil, fields.count > 1 else { throw error }
                        values[key] = fields[1]
                    }
                    continue
                }
                guard key == "gfc" else { throw Problem("只接收静态 gfc 系数，请先处理时变项。", line: i+1) }
                guard fields.count >= 5, let n = Int(fields[1]), let m = Int(fields[2]),
                      (0...original).contains(n), (0...n).contains(m) else { throw error }
                if n > degree { continue }
                let k = index(n,m)
                guard terms[k] == nil, let c = number(fields[3]), let s = number(fields[4]),
                      abs(c) <= (n == 0 ? 1 : 0.002), abs(s) <= 0.002, m > 0 || s == 0 else { throw error }
                if n == 0 { guard abs(c-1) < 1e-10 else { throw error } }
                if n == 1 { guard c == 0, s == 0 else { throw Problem("请用地心原点的重力场。", line: i+1) } }
                // Convert fully normalized coefficients into the unnormalized basis
                // of the solid harmonics recurrence (no Condon–Shortley phase).
                var scale = Double((2*n+1) * (m == 0 ? 1 : 2))
                if m > 0 { for a in (n-m+1)...(n+m) { scale /= Double(a) } }
                terms[k] = SIMD2(c,s) * sqrt(scale)
            }
            guard reading, let gm = values["earth_gravity_constant"].flatMap(number), (3.98e14...4e14).contains(gm),
                  let r = values["radius"].flatMap(number), (6.35e6...6.4e6).contains(r),
                  let label = values["modelname"], label.utf8.count <= 64,
                  label.allSatisfy({ $0.isLetter || $0.isNumber || "-_.()+".contains($0) }) else {
                throw Problem("请核对重力场名称、地球引力常数与参考半径（米制）。")
            }
            var coefficients = [SIMD2<Double>](repeating: .zero, count: index(degree+1,0))
            for k in 3..<coefficients.count {
                guard let pair = terms[k] else { throw Problem("静态重力场缺少所需阶次的系数。") }
                coefficients[k] = pair
            }
            let tide = values["tide_system"] ?? "unknown"
            guard ["zero_tide","tide_free","mean_tide","unknown"].contains(tide) else {
                throw Problem("请核对重力场潮汐系统。")
            }
            return .init(name: label, degree: degree, order: degree, originalDegree: original, mu: gm * 1e-9,
                         radius: r * 1e-3, tide: tide, cs: coefficients)
        }

        /// Terrestrial perturbation only. Solid harmonics in Cartesian coordinates
        /// keep tesseral and sectorial accelerations well-conditioned at both poles.
        func perturbation(at p: SIMD3<Double>) -> SIMD3<Double> {
            var workspace = [SIMD2<Double>]()
            return perturbation(at: p, workspace: &workspace)
        }

        /// Each propagator owns one triangle. Never share it between satellites.
        func perturbation(at p: SIMD3<Double>, workspace h: inout [SIMD2<Double>]) -> SIMD3<Double> {
            let rr = (p*p).sum(), scale = radius / rr
            let a = p * scale, q = radius * scale
            let count = Self.index(degree+2,0)
            if h.count < count { h = .init(repeating: .zero, count: count) }
            h[0] = SIMD2(sqrt(q), 0)
            for n in 1...(degree+1) {
                let i = Self.index(n,0), prev = i - n, f = Double(2*n-1)
                let alpha: Double = a.z * f
                if n <= order+2 {
                    let d = h[i-1]
                    h[i+n] = SIMD2(a.x*d.x - a.y*d.y, a.x*d.y + a.y*d.x) * f
                    h[i+n-1] = d * alpha
                }
                for m in 0..<min(n-1,order+2) {
                    let b = h[prev+m] * alpha
                    let c: SIMD2<Double> = h[prev-n+1+m] * (Double(n+m-1) * q)
                    h[i+m] = (b-c) / Double(n-m)
                }
            }
            var acc = SIMD3<Double>.zero
            for n in 2...degree {
                let i = Self.index(n,0), j = i + n + 1
                let zonal = cs[i].x
                acc -= SIMD3(h[j+1].x, h[j+1].y, Double(n+1)*h[j].x) * zonal
                if order == 0 { continue }
                for m in 1...min(n, order) {
                    let c = cs[i+m], k = j + m
                    let d = Double(n-m+1)
                    let a = h[k+1], b = h[k-1] * (d * (d+1))
                    acc.x += ((b-a)*c).sum() / 2
                    acc.y += ((a.x+b.x)*c.y - (a.y+b.y)*c.x) / 2
                    acc.z -= (h[k]*c).sum() * d
                }
            }
            return acc * (mu / (radius*radius))
        }
    }
}
