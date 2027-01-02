import Foundation

/// Near-Earth SGP4 using the WGS-72 gravity constants, following Vallado et al.,
/// AIAA 2006-6753. Reference implementation and license in docs/DutySGP4-license.md.
/// All propagation coefficients are immutable so evaluation order does not affect the result.
struct DutySGP4: Sendable {
    let epoch: Date
    let catalogID: String

    private enum Problem: String, LocalizedError {
        case format = "TLE 格式错误，请核对两行各 69 个字符的固定列。"
        case checksum = "TLE 校验和错误，请重新获取完整的轨道根数。"
        case identity = "TLE 卫星编号无效或两行编号不一致。"
        case epoch = "TLE 历元无效，请核对年份和年内日序。"
        case elements = "TLE 轨道根数超出有效范围。"
        case deepSpace = "轨道周期达到 225 分钟，当前仅支持近地 SGP4，暂不支持深空轨道。"
        case propagation = "SGP4 推算失败，轨道可能已衰减，请更新根数或缩短推算时间。"
        var errorDescription: String? { rawValue }
    }

    private enum Earth {
        static let radius = 6_378.135
        static let xke = 60 / sqrt(radius * radius * radius / 398_600.8)
        static let j2 = 0.001082616, j4 = -0.00000165597
        static let j3OverJ2 = -0.00000253881 / j2
    }

    private let tle: Elements

    /// Mean elements at the printed epoch. Do not confuse with instantaneous PVT.
    var catalogAngles: (inc: Double, node: Double, eccentricity: Double, revs: Double) {
        (tle.inclination*180 / .pi, tle.node*180 / .pi, tle.eccentricity, tle.motion*1440/(2 * .pi))
    }
    private let motion, axis, anomalyRate, perigeeRate, nodeRate: Double
    private let c1, c4, nodeDrag, longitudeJ3, eccentricityJ3: Double
    private let higher: HigherDrag?

    /// Higher powers of time are omitted below 220 km perigee.
    private struct HigherDrag: Sendable {
        let eta, c5, perigee, anomaly, initial, d2, d3, d4, t3, t4, t5: Double
    }

    init(line1: String, line2: String) throws {
        try self.init(Elements(line1, line2))
    }

    /// OMM carries full catalog numbers and UTC epochs. Keep the original precision
    /// instead of packing the elements into a five-column, two-digit-year TLE.
    init(ommID: String, epoch: Date, bstar: Double, inclination: Double, node: Double,
         eccentricity: Double, perigee: Double, anomaly: Double, meanMotion: Double) throws {
        try self.init(Elements(ommID: ommID, epoch: epoch, bstar: bstar, inclination: inclination,
                               node: node, eccentricity: eccentricity, perigee: perigee,
                               anomaly: anomaly, meanMotion: meanMotion))
    }

    private init(_ elements: Elements) throws {
        tle = elements
        epoch = elements.epoch
        catalogID = elements.id
        let e = elements.eccentricity, beta2 = 1 - e * e, beta = sqrt(beta2)
        let c = cos(elements.inclination), s = sin(elements.inclination)
        let c2 = c * c, c4i = c2 * c2, k = 3 * c2 - 1

        // Remove the Kozai contribution before choosing the 225-minute branch.
        let approx = pow(Earth.xke / elements.motion, 2.0 / 3)
        let correction = 0.75 * Earth.j2 * k / (beta * beta2)
        let delta = correction / (approx * approx)
        let improved = approx * (1 - delta * delta - delta * (1.0 / 3 + 134 * delta * delta / 81))
        let n = elements.motion / (1 + correction / (improved * improved))
        guard n > 0, n.isFinite else { throw Problem.elements }
        guard 2 * .pi / n < 225 else { throw Problem.deepSpace }
        let a = pow(Earth.xke / n, 2.0 / 3)
        let height = (a * (1 - e) - 1) * Earth.radius
        // A re-entry TLE can still describe a valid portion of the last orbit.
        // As in Vallado's verification case 28872, test the instantaneous radius below.
        guard a > 1 else { throw Problem.elements }
        motion = n
        axis = a

        // Secular gravity through J4, rates in radians per minute.
        let p = a * beta2, invP2 = 1 / (p * p)
        let f = 1.5 * Earth.j2 * invP2 * n
        let g = 0.5 * f * Earth.j2 * invP2
        let h = -0.46875 * Earth.j4 * invP2 * invP2 * n
        anomalyRate = n + 0.5 * f * beta * k + g * beta * (13 - 78 * c2 + 137 * c4i) / 16
        perigeeRate = 0.5 * f * (5 * c2 - 1) + g * (7 - 114 * c2 + 395 * c4i) / 16
            + h * (3 - 36 * c2 + 49 * c4i)
        nodeRate = -f * c + (0.5 * g * (4 - 19 * c2) + 2 * h * (3 - 7 * c2)) * c
        eccentricityJ3 = -0.5 * Earth.j3OverJ2 * s
        longitudeJ3 = -0.25 * Earth.j3OverJ2 * s * (3 + 5 * c) / max(1 + c, 1.5e-12)

        // Drag. The SGP4 reference atmosphere is adjusted for perigees below 156 km.
        let floorKM = min(78, max(20, height - 78))
        let atmosphere = 1 + floorKM / Earth.radius
        let tsi = 1 / (a - atmosphere)
        let eta = a * e * tsi, eta2 = eta * eta, eEta = e * eta
        let psi2 = abs(1 - eta2)
        guard psi2 > 0, tsi > 0 else { throw Problem.elements }
        let coefficient = pow((120 - floorKM) / Earth.radius, 4) * pow(tsi, 4)
        let scale = coefficient / pow(psi2, 3.5)
        let c2Drag = a * (1 + 1.5 * eta2 + eEta * (4 + eta2))
            + 0.375 * Earth.j2 * tsi / psi2 * k * (8 + 3 * eta2 * (8 + eta2))
        let drag = elements.bstar * scale * n * c2Drag
        c1 = drag
        nodeDrag = -3.5 * beta2 * f * c * drag
        let zonal = -3 * k * (1 - 2 * eEta + eta2 * (1.5 - 0.5 * eEta))
            + 0.75 * (1 - c2) * (2 * eta2 - eEta * (1 + eta2)) * cos(2 * elements.perigee)
        let c4Drag = eta * (2 + 0.5 * eta2) + e * (0.5 + 2 * eta2) - Earth.j2 * tsi / (a * psi2) * zonal
        c4 = 2 * n * scale * a * beta2 * c4Drag
        if height >= 220 {
            let c3 = e > 1e-4 ? -2 * coefficient * tsi * Earth.j3OverJ2 * n * s / e : 0
            let c5 = 2 * scale * a * beta2 * (1 + 2.75 * (eta2 + eEta) + eEta * eta2)
            let squared = drag * drag
            let d2 = 4 * a * tsi * squared
            let factor = d2 * tsi * drag / 3
            let d3 = (17 * a + atmosphere) * factor
            let d4 = 0.5 * factor * a * tsi * (221 * a + 31 * atmosphere) * drag
            let t4 = (3 * d3 + drag * (12 * d2 + 10 * squared)) / 4
            let t5 = (3 * d4 + 12 * drag * d3 + 6 * d2 * d2 + 15 * squared * (2 * d2 + squared)) / 5
            higher = HigherDrag(eta: eta, c5: c5, perigee: elements.bstar * c3 * cos(elements.perigee),
                                anomaly: e > 1e-4 ? -(2.0 / 3) * coefficient * elements.bstar / eEta : 0,
                                initial: pow(1 + eta * cos(elements.anomaly), 3),
                                d2: d2, d3: d3, d4: d4, t3: d2 + 2 * squared, t4: t4, t5: t5)
        } else {
            higher = nil
        }
        _ = try position(at: epoch)
    }

    /// TEME position in km and inertial velocity in km/s. The caller controls TLE freshness.
    func position(at date: Date) throws -> (position: SIMD3<Double>, velocity: SIMD3<Double>) {
        let t = date.timeIntervalSince(epoch) / 60
        guard t.isFinite else { throw Problem.propagation }
        let t2 = t * t
        var anomaly = tle.anomaly + anomalyRate * t
        var perigee = tle.perigee + perigeeRate * t
        let node = tle.node + nodeRate * t + nodeDrag * t2
        var size = 1 - c1 * t
        var dragE = tle.bstar * c4 * t
        var dragL = 1.5 * c1 * t2
        if let d = higher {
            let change = d.perigee * t + d.anomaly * (pow(1 + d.eta * cos(anomaly), 3) - d.initial)
            anomaly += change
            perigee -= change
            let t3 = t2 * t, t4 = t3 * t
            size -= d.d2 * t2 + d.d3 * t3 + d.d4 * t4
            dragE += tle.bstar * d.c5 * (sin(anomaly) - sin(tle.anomaly))
            dragL += d.t3 * t3 + t4 * (d.t4 + t * d.t5)
        }
        let a = axis * size * size
        let meanE = tle.eccentricity - dragE
        guard size > 0, a.isFinite, meanE >= -0.001, meanE < 1 else { throw Problem.propagation }
        let e = max(1e-6, meanE)
        let n = Earth.xke / pow(a, 1.5)
        let inverseP = 1 / (a * (1 - e * e))
        let ex = e * cos(perigee)
        let ey = e * sin(perigee) + inverseP * eccentricityJ3
        let longitude = anomaly + motion * dragL + perigee + inverseP * longitudeJ3 * ex
        let u = longitude.truncatingRemainder(dividingBy: 2 * .pi)

        // Generalized Kepler equation with bounded Newton corrections.
        var angle = u
        var converged = false
        for _ in 0..<10 {
            let x = cos(angle), y = sin(angle)
            let step = (u - ey * x + ex * y - angle) / (1 - ex * x - ey * y)
            if abs(step) < 1e-12 {
                converged = true
                break
            }
            angle += min(0.95, max(-0.95, step))
        }
        let beta2 = 1 - (ex * ex + ey * ey)
        guard converged, beta2 > 0 else { throw Problem.propagation }
        let p = a * beta2, beta = sqrt(beta2)
        let x = cos(angle), y = sin(angle)
        let r = a * (1 - ex * x - ey * y)
        let esin = ex * y - ey * x
        let w = esin / (1 + beta)
        let sinu = a / r * (y - ey - ex * w)
        let cosu = a / r * (x - ex + ey * w)
        let sin2u = 2 * sinu * cosu, cos2u = 1 - 2 * sinu * sinu

        // J2 short-period terms and the resulting radial and transverse directions.
        let c = cos(tle.inclination), c2 = c * c, k = 3 * c2 - 1
        let f = 0.5 * Earth.j2 / p, g = f / p
        let radius = r * (1 - 1.5 * g * beta * k) + 0.5 * f * (1 - c2) * cos2u
        guard radius >= 1, radius.isFinite else { throw Problem.propagation }
        let latitude = atan2(sinu, cosu) - 0.25 * g * (7 * c2 - 1) * sin2u
        let ascending = node + 1.5 * g * c * sin2u
        let inclination = tle.inclination + 1.5 * g * c * sin(tle.inclination) * cos2u
        let radialSpeed = sqrt(a) * esin / r - n * f * (1 - c2) * sin2u / Earth.xke
        let transverseSpeed = sqrt(p) / r + n * f * ((1 - c2) * cos2u + 1.5 * k) / Earth.xke
        let alongNode = SIMD3(cos(ascending), sin(ascending), 0.0)
        let acrossNode = SIMD3(-sin(ascending) * cos(inclination), cos(ascending) * cos(inclination), sin(inclination))
        let radial = alongNode * cos(latitude) + acrossNode * sin(latitude)
        let transverse = acrossNode * cos(latitude) - alongNode * sin(latitude)
        let speed = radial * radialSpeed + transverse * transverseSpeed
        return (radial * (radius * Earth.radius), speed * (Earth.radius * Earth.xke / 60))
    }
}

private extension DutySGP4 {
    /// Fixed-column NORAD TLE, with the 1957–2056 two-digit year convention.
    struct Elements: Sendable {
        let id: String
        let epoch: Date
        let bstar, inclination, node, eccentricity, perigee, anomaly, motion: Double

        init(ommID: String, epoch: Date, bstar: Double, inclination: Double, node: Double,
             eccentricity: Double, perigee: Double, anomaly: Double, meanMotion: Double) throws {
            guard (1...9).contains(ommID.utf8.count), ommID.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(ommID), number > 0 else { throw Problem.identity }
            guard epoch.timeIntervalSince1970.isFinite, abs(bstar) < 1e9, (0...180).contains(inclination),
                  (0..<360).contains(node), (0..<1).contains(eccentricity), (0..<360).contains(perigee),
                  (0..<360).contains(anomaly), meanMotion > 0, meanMotion <= 18 else { throw Problem.elements }
            // Keep existing favorites and leading zeroes for legacy catalog numbers.
            id = String(format: "%05d", number)
            self.epoch = epoch
            self.bstar = bstar
            let radians = Double.pi / 180
            self.inclination = inclination * radians
            self.node = node * radians
            self.eccentricity = eccentricity
            self.perigee = perigee * radians
            self.anomaly = anomaly * radians
            motion = meanMotion * 2 * .pi / 1440
        }

        init(_ line1: String, _ line2: String) throws {
            let a = try Self.checked(line1, number: "1")
            let b = try Self.checked(line2, number: "2")
            guard [8, 17, 32, 43, 52, 61, 63].allSatisfy({ a[$0] == " " }),
                  [7, 16, 25, 33, 42, 51].allSatisfy({ b[$0] == " " }),
                  "UCS".contains(a[7]), "02 ".contains(a[62]),
                  a[9..<17].allSatisfy({ $0 == " " || $0.isNumber || $0.isUppercase }) else {
                throw Problem.format
            }
            // Alpha-5 skips I and O. Preserve leading zeros and the original catalog encoding.
            let digits = a[2..<7]
            guard digits == b[2..<7], digits.dropFirst().allSatisfy(\.isNumber),
                  (a[2].isNumber || "ABCDEFGHJKLMNPQRSTUVWXYZ".contains(a[2])),
                  String(digits) != "00000" else { throw Problem.identity }
            id = String(digits)

            guard a[23] == ".", a[18..<23].allSatisfy(\.isNumber), a[24..<32].allSatisfy(\.isNumber),
                  let yy = Int(String(a[18..<20])), let day = Int(String(a[20..<23])),
                  let fraction = Double(String(a[24..<32])) else { throw Problem.epoch }
            let year = yy < 57 ? 2000 + yy : 1900 + yy
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            guard let start = utc.date(from: DateComponents(year: year, month: 1, day: 1)),
                  let days = utc.range(of: .day, in: .year, for: start), days.contains(day) else {
                throw Problem.epoch
            }
            epoch = start.addingTimeInterval((Double(day - 1) + fraction / 1e8) * 86_400)

            // SGP4 uses BSTAR, not the first and second derivatives. Validate all three.
            guard " +-".contains(a[33]), a[34] == ".", a[35..<43].allSatisfy(\.isNumber),
                  Self.paddedInteger(a[64..<68]), Self.paddedInteger(b[63..<68]) else { throw Problem.format }
            _ = try Self.impliedDecimal(a[44..<52])
            bstar = try Self.impliedDecimal(a[53..<61])

            func decimal(_ range: Range<Int>, places: Int = 4) throws -> Double {
                let dot = range.upperBound - places - 1
                guard b[dot] == ".", Self.paddedInteger(b[range.lowerBound..<dot]),
                      b[(dot + 1)..<range.upperBound].allSatisfy(\.isNumber),
                      let value = Double(String(b[range].drop(while: { $0 == " " }))) else { throw Problem.format }
                return value
            }
            let i = try decimal(8..<16), ascending = try decimal(17..<25)
            let omega = try decimal(34..<42), mean = try decimal(43..<51)
            let revolutions = try decimal(52..<63, places: 8)
            guard b[26..<33].allSatisfy(\.isNumber), let e = Double(String(b[26..<33])),
                  i <= 180, ascending < 360, omega < 360, mean < 360,
                  revolutions > 0, revolutions <= 18 else { throw Problem.elements }
            let radians = Double.pi / 180
            inclination = i * radians
            node = ascending * radians
            eccentricity = e / 1e7
            perigee = omega * radians
            anomaly = mean * radians
            motion = revolutions * 2 * .pi / 1440
        }

        private static func checked(_ line: String, number: Character) throws -> [Character] {
            let text = line.trimmingCharacters(in: .newlines)
            guard text.utf8.count == 69, text.utf8.allSatisfy({ (32...126).contains($0) }) else {
                throw Problem.format
            }
            let chars = Array(text)
            guard chars[0] == number, chars[1] == " " else { throw Problem.format }
            let sum = chars.prefix(68).reduce(0) { $0 + ($1.wholeNumberValue ?? ($1 == "-" ? 1 : 0)) }
            guard chars[68].wholeNumberValue == sum % 10 else { throw Problem.checksum }
            return chars
        }

        private static func paddedInteger(_ field: ArraySlice<Character>) -> Bool {
            let digits = field.drop(while: { $0 == " " })
            return !digits.isEmpty && digits.allSatisfy(\.isNumber)
        }

        /// Eight columns ±NNNNN±E, with an implicit decimal point before the mantissa.
        private static func impliedDecimal(_ field: ArraySlice<Character>) throws -> Double {
            let chars = Array(field)
            guard " +-".contains(chars[0]), chars[1...5].allSatisfy(\.isNumber),
                  let numerator = Double(String(chars[1...5])), "+-".contains(chars[6]),
                  let exponent = chars[7].wholeNumberValue else { throw Problem.format }
            let sign = chars[0] == "-" ? -1.0 : 1.0
            return sign * numerator / 1e5 * pow(10, Double(chars[6] == "-" ? -exponent : exponent))
        }
    }
}
