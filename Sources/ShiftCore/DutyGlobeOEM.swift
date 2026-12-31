import Foundation

/// Offline subset of the CCSDS Orbit Ephemeris Message key-value notation.
/// Only Earth-fixed Cartesian states are accepted. An inertial state requires Earth orientation data.
enum DutyGlobeOEM {
    private typealias Problem = DutyGlobeCSV.Problem
    private typealias Point = DutyGlobe.Point

    struct State: Sendable {
        let segment: Int
        let position: SIMD3<Double>   // ECEF km, +X Greenwich, +Y east, +Z north
        let velocity: SIMD3<Double>   // km/s in the same rotating frame

        func interpolated(to end: State, fraction t: Double, span: Double) -> DutyGlobe.Point {
            // Cubic Hermite in the file's Cartesian frame. Derivatives are per second.
            let u = 1 - t
            let left = position * ((1 + 2 * t) * u * u) + velocity * (span * t * u * u)
            let right = end.position * ((1 + 2 * u) * t * t) - end.velocity * (span * u * t * t)
            return Self.geodetic(left + right)
        }

        /// The cubic lies in the convex hull of its Bézier controls. A plane separating
        /// the hull from a sphere enclosing WGS84 rules out a path through Earth.
        /// Subdivide long arcs where the chord alone would be too conservative.
        func clearsEarth(to end: State, span: Double) -> Bool {
            typealias V = SIMD3<Double>
            func clear(_ a: V, _ b: V, _ c: V, _ d: V, depth: Int) -> Bool {
                let axis = a + d
                let bound = Point.wgs84A * sqrt((axis * axis).sum())
                if (a * axis).sum() > bound, (b * axis).sum() > bound,
                   (c * axis).sum() > bound, (d * axis).sum() > bound { return true }
                guard depth > 0 else { return false }
                let ab = (a + b) * 0.5, bc = (b + c) * 0.5, cd = (c + d) * 0.5
                let left = (ab + bc) * 0.5, right = (bc + cd) * 0.5
                let middle = (left + right) * 0.5
                return clear(a, ab, left, middle, depth: depth - 1)
                    && clear(middle, right, cd, d, depth: depth - 1)
            }
            let b = position + velocity * (span / 3)
            let c = end.position - end.velocity * (span / 3)
            return clear(position, b, c, end.position, depth: 3)
        }

        /// Iterate the WGS84 prime vertical radius. Project height along the normal even at a pole.
        static func geodetic(_ p: SIMD3<Double>) -> DutyGlobe.Point {
            let a = Point.wgs84A, e2 = Point.wgs84E2
            let r = hypot(p.x, p.y)
            var lat = atan2(p.z, r * (1 - e2))
            for _ in 0..<6 {
                let sine = sin(lat)
                let n = a / sqrt(1 - e2 * sine * sine)
                lat = atan2(p.z + e2 * n * sine, r)
            }
            let sine = sin(lat)
            let height = r * cos(lat) + p.z * sine - a * sqrt(1 - e2 * sine * sine)
            return .init(latitude: lat / DutyGlobe.radians,
                         longitude: r == 0 ? 0 : atan2(p.y, p.x) / DutyGlobe.radians,
                         altitude: height)
        }
    }

    private struct Segment {
        let number: Int
        let name: String
        let id: String
        let start: Date
        let stop: Date

        init(fields: [String: String], number: Int, utc: inout DutyGlobeCSV.UTCParser) throws {
            guard let name = fields["OBJECT_NAME"], let id = fields["OBJECT_ID"],
                  [name, id].allSatisfy({ $0.count <= 64 && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else {
                throw Problem("OEM 需要 OBJECT_NAME 与 OBJECT_ID，各为 1 至 64 个可见字符。", line: number)
            }
            guard fields["CENTER_NAME"]?.uppercased() == "EARTH", fields["TIME_SYSTEM"] == "UTC" else {
                throw Problem("OEM 仅支持地心 EARTH 与 UTC 时间。", line: number)
            }
            let frames = ["ITRF", "ITRF93", "ITRF97", "ITRF2000", "ITRF2005", "ITRF2008", "ITRF2014",
                          "ITRF2020", "WGS84", "WGS-84"]
            guard let frame = fields["REF_FRAME"], frames.contains(frame) else {
                throw Problem("请先将 OEM 转换为 ITRF 或 WGS84 地固坐标系。", line: number)
            }
            guard let start = fields["START_TIME"].flatMap({ utc.oemDate($0) }),
                  let stop = fields["STOP_TIME"].flatMap({ utc.oemDate($0) }), start < stop else {
                throw Problem("OEM 的 START_TIME 和 STOP_TIME 须为先后两个有效 UTC 时刻。", line: number)
            }
            if let from = fields["USEABLE_START_TIME"], utc.oemDate(from) != start {
                throw Problem("请先将 OEM 裁剪到可用时间范围。", line: number)
            }
            if let to = fields["USEABLE_STOP_TIME"], utc.oemDate(to) != stop {
                throw Problem("请先将 OEM 裁剪到可用时间范围。", line: number)
            }
            self.number = number
            self.name = name
            self.id = id
            self.start = start
            self.stop = stop
        }

        func sample(_ row: String, line: Int, utc: inout DutyGlobeCSV.UTCParser) throws -> DutyGlobe.Sample {
            let values = row.split(whereSeparator: \.isWhitespace)
            guard values.count == 7, let date = utc.oemDate(String(values[0])) else {
                throw Problem("OEM 状态行须为 UTC 时刻与六个数值 X Y Z VX VY VZ。", line: line)
            }
            let v = values.dropFirst().compactMap { token -> Double? in
                // Swift also accepts hexadecimal floating-point literals, outside KVN.
                guard let value = Double(token), value.isFinite,
                      !token.contains("x"), !token.contains("X") else { return nil }
                return value
            }
            guard v.count == 6 else { throw Problem("OEM 状态向量含无效数字。", line: line) }
            let state = State(segment: number, position: .init(v[0], v[1], v[2]), velocity: .init(v[3], v[4], v[5]))
            let point = State.geodetic(state.position)
            guard (80...50_000).contains(point.altitude), (state.velocity * state.velocity).sum() <= 400 else {
                throw Problem("请核对 OEM 单位，高度限 80 至 50,000 千米，速度不超过 20 千米/秒。", line: line)
            }
            return .init(date: date, point: point, state: state)
        }
    }

    static func parse(_ lines: [Substring]) throws -> DutyGlobe.Dataset {
        let limit = DutyGlobeCSV.maxRows
        guard lines.count <= limit || (lines.count == limit + 1 && lines.last?.isEmpty == true) else {
            throw Problem("OEM 文件最多 60,000 行。")
        }
        let headerKeys: Set<String> = ["CCSDS_OEM_VERS", "CREATION_DATE", "ORIGINATOR", "MESSAGE_ID", "CLASSIFICATION"]
        let metaKeys: Set<String> = ["OBJECT_NAME", "OBJECT_ID", "CENTER_NAME", "REF_FRAME", "TIME_SYSTEM",
                                     "START_TIME", "STOP_TIME", "USEABLE_START_TIME", "USEABLE_STOP_TIME",
                                     "INTERPOLATION", "INTERPOLATION_DEGREE"]
        var utc = DutyGlobeCSV.UTCParser()
        var samples: [String: [DutyGlobe.Sample]] = [:]
        var ids: [String: String] = [:]
        var fields: [String: String] = [:]
        var inHeader = true
        var segment: Segment?
        var count = 0

        func finish(_ s: Segment) throws {
            guard count >= 2, samples[s.name]?.last?.date == s.stop else {
                throw Problem("OEM 每段至少要有两个采样点，末点时间应为 STOP_TIME。", line: s.number)
            }
        }

        for (offset, raw) in lines.enumerated() {
            if offset % 256 == 0 { try Task.checkCancellation() }
            let line = offset + 1
            guard raw.utf8.count <= 512 else { throw Problem("OEM 单行超过 512 字节。", line: line) }
            let row = raw.trimmingCharacters(in: .whitespaces)
            if row.isEmpty || row == "COMMENT" || row.hasPrefix("COMMENT ") || row.hasPrefix("COMMENT\t") { continue }
            if row == "META_START" {
                if let previous = segment { try finish(previous) }
                else if !inHeader { throw Problem("OEM 缺少 META_STOP。", line: line) }
                if inHeader {
                    guard let version = fields["CCSDS_OEM_VERS"], ["1.0", "2.0", "3.0"].contains(version) else {
                        throw Problem("请使用 CCSDS OEM 1.0、2.0 或 3.0 键值文本。")
                    }
                    if let created = fields["CREATION_DATE"], utc.oemDate(created) == nil {
                        throw Problem("OEM 的 CREATION_DATE 不是有效的 UTC 时刻。")
                    }
                    inHeader = false
                }
                segment = nil
                fields.removeAll(keepingCapacity: true)
            } else if row == "META_STOP" {
                guard !inHeader, segment == nil else { throw Problem("OEM 缺少 META_START。", line: line) }
                let s = try Segment(fields: fields, number: line, utc: &utc)
                guard ids[s.name] == s.id || (ids[s.name] == nil && !ids.values.contains(s.id)) else {
                    throw Problem("OEM 的卫星名称与编号须一一对应。", line: line)
                }
                if let previous = samples[s.name]?.last, s.start <= previous.date {
                    throw Problem("同一卫星的 OEM 分段须按时间递增且不能重叠。", line: line)
                }
                ids[s.name] = s.id
                guard ids.count <= 64 else { throw Problem("一次最多导入 64 颗卫星。") }
                segment = s
                count = 0
            } else if let s = segment {
                let sample = try s.sample(row, line: line, utc: &utc)
                if count == 0 {
                    guard sample.date == s.start else { throw Problem("OEM 首点时间应为 START_TIME。", line: line) }
                } else if let previous = samples[s.name]?.last {
                    let dt = sample.date.timeIntervalSince(previous.date)
                    guard dt > 0, sample.date <= s.stop else {
                        throw Problem("OEM 采样时间须在分段范围内严格递增。", line: line)
                    }
                    if dt <= 300, let a = previous.state, let b = sample.state {
                        let d = b.position - a.position
                        guard (d * d).sum() <= 400 * dt * dt else {
                            throw Problem("相邻 OEM 位置变化超过 20 千米/秒，请核对时间与单位。", line: line)
                        }
                        guard a.clearsEarth(to: b, span: dt) else {
                            throw Problem("OEM 插值轨迹可能穿过地球，请核对位置、速度与采样间隔。", line: line)
                        }
                    }
                }
                samples[s.name, default: []].append(sample)
                count += 1
            } else {
                let pair = row.split(separator: "=", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard pair.count == 2, !pair[1].isEmpty, (inHeader ? headerKeys : metaKeys).contains(pair[0]),
                      fields[pair[0]] == nil else {
                    throw Problem("OEM 键值缺失、重复或暂不支持，请核对文件。", line: line)
                }
                fields[pair[0]] = pair[1]
            }
        }
        guard let segment else { throw Problem("OEM 缺少完整的元数据与状态向量。") }
        try finish(segment)
        let tracks = samples.map { DutyGlobe.Track(name: $0.key, samples: $0.value) }.sorted { $0.name < $1.name }
        return .init(tracks: tracks, stations: [])
    }
}

private extension DutyGlobeCSV.UTCParser {
    /// CCSDS calendar and ordinal UTC, optional Z and up to nine fractional digits.
    mutating func oemDate(_ source: String) -> Date? {
        guard source.utf8.count <= 30, source.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let body = source.hasSuffix("Z") ? source.dropLast() : source[...]
        let pieces = body.split(separator: ".", omittingEmptySubsequences: false)
        var fraction = 0.0
        if pieces.count == 2 {
            guard (1...9).contains(pieces[1].count), pieces[1].allSatisfy(\.isNumber),
                  let number = Double("0." + pieces[1]) else { return nil }
            fraction = number
        } else if pieces.count != 1 { return nil }
        let stamp = pieces[0]
        if stamp.count == 19 { return date(stamp + "Z")?.addingTimeInterval(fraction) }
        guard stamp.count == 17, stamp.dropFirst(4).first == "-", let year = Int(stamp.prefix(4)) else { return nil }
        let digits = stamp.dropFirst(5).prefix(3)
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        guard digits.allSatisfy(\.isNumber), let day = Int(digits), (1...(leap ? 366 : 365)).contains(day),
              let base = date("\(stamp.prefix(4))-01-01\(stamp.suffix(9))Z") else { return nil }
        return base.addingTimeInterval(Double(day - 1) * 86_400 + fraction)
    }
}
