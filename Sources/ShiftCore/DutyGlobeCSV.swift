import Foundation

/// Unquoted UTF-8 CSV, with a WGS84 geodetic ground track and ellipsoidal heights in km.
/// kind,name,utc,latitude,longitude,altitude_km
/// station,示例站,,36,110,
/// satellite,示例星,2026-01-01T00:00:00Z,32,111,520
/// satellite,示例星,2026-01-01T00:01:00Z,35.6,110.1,520
enum DutyGlobeCSV {
    static let header = "kind,name,utc,latitude,longitude,altitude_km"
    static let limit = 8 * 1_024 * 1_024
    static let maxRows = 60_000

    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String, line: Int? = nil) {
            self.message = line.map { "第 \($0) 行，\(message)" } ?? message
        }
    }

    /// Produce a usable offline example as well as the format specification.
    static func example(epoch: Date) -> Data {
        let epoch = Date(timeIntervalSince1970: floor(epoch.timeIntervalSince1970 / 60) * 60)
        let dataset = DutyGlobe.Dataset.demo(epoch: epoch)
        let iso = ISO8601DateFormatter()
        var rows = [header]
        for station in dataset.stations {
            rows.append("station,\(station.name),,\(station.point.latitude),\(station.point.longitude),")
        }
        for seconds in stride(from: 0, through: 3_600, by: 60) {
            let date = epoch.addingTimeInterval(Double(seconds))
            for track in dataset.tracks {
                guard let point = track.position(at: date) else { continue }
                rows.append("satellite,\(track.name),\(iso.string(from: date)),\(point.latitude),\(point.longitude),\(point.altitude)")
            }
        }
        return Data((rows.joined(separator: "\r\n") + "\r\n").utf8)
    }

    /// ISO UTC only. Conversion of the same day many thousands of times dominates a large import.
    struct UTCParser {
        private var calendar: Calendar = {
            var result = Calendar(identifier: .gregorian)
            result.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            return result
        }()
        private var days: [Int: Date] = [:]

        mutating func date(_ source: String) -> Date? {
            let bytes = Array(source.utf8)
            guard (bytes.count == 20 || bytes.count == 24),
                  bytes[4] == 45, bytes[7] == 45, bytes[10] == 84, bytes[13] == 58,
                  bytes[16] == 58, bytes.last == 90 else { return nil }
            func integer(_ range: Range<Int>) -> Int? {
                var total = 0
                for digit in bytes[range] {
                    guard (48...57).contains(digit) else { return nil }
                    total = total * 10 + Int(digit) - 48
                }
                return total
            }
            guard let year = integer(0..<4), year >= 1583, let month = integer(5..<7), let day = integer(8..<10),
                  let hour = integer(11..<13), hour < 24, let minute = integer(14..<16), minute < 60,
                  let second = integer(17..<19), second < 60 else { return nil }
            var milliseconds = 0
            if bytes.count == 24 {
                guard bytes[19] == 46, let fractional = integer(20..<23) else { return nil }
                milliseconds = fractional
            }
            let stamp = year * 10_000 + month * 100 + day
            if days[stamp] == nil {
                let components = DateComponents(year: year, month: month, day: day)
                guard let date = calendar.date(from: components), calendar.date(date, matchesComponents: components) else { return nil }
                days[stamp] = date
            }
            return days[stamp]?.addingTimeInterval(Double(hour * 3_600 + minute * 60 + second) + Double(milliseconds) / 1_000)
        }
    }

    static func parse(_ data: Data, orientation: DutyPrecision.Table? = nil) throws -> DutyGlobe.Dataset {
        guard data.count <= limit else { throw Problem("文件超过 8 MB，请按日期分成较小的文件。") }
        guard let text = String(data: data, encoding: .utf8) else { throw Problem("请使用 UTF-8 编码的 CSV、OEM 或 SP3。") }
        let lines = text.drop(while: { $0 == "\u{feff}" })
            .split(maxSplits: maxRows + 2, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if let first = lines.first, first.hasPrefix("#c") || first.hasPrefix("#d") {
            return try DutyGlobeSP3.parse(lines,orientation:orientation)
        }
        if let first = lines.first(where: { !$0.allSatisfy(\.isWhitespace) }),
           first.drop(while: \.isWhitespace).hasPrefix("CCSDS_OEM_VERS") {
            return try DutyGlobeOEM.parse(lines, orientation: orientation)
        }
        guard lines.first?.trimmingCharacters(in: .whitespaces).lowercased() == header else {
            throw Problem("文件头无法识别，请核对 CSV 模板或使用 CCSDS OEM、SP3-c/d。")
        }
        guard lines.count <= maxRows + 2 else { throw Problem("一次最多导入 60,000 行。") }
        var utcParser = UTCParser()
        var stations: [DutyGlobe.Station] = []
        var samples: [String: [DutyGlobe.Sample]] = [:]
        var timestamps: [String: Set<Date>] = [:]
        for (index, line) in lines.enumerated().dropFirst() where !line.isEmpty {
            let row = index + 1
            if row % 256 == 0 { try Task.checkCancellation() }
            guard index <= maxRows, line.utf8.count <= 512 else { throw Problem("超过导入限制。", line: row) }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 6, !line.contains("\"") else {
                throw Problem("应有 6 列，名称不能包含逗号或引号。", line: row)
            }
            let name = fields[1]
            guard !name.isEmpty, name.count <= 64, name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw Problem("名称须为 1 至 64 个可见字符。", line: row)
            }
            guard let lat = Double(fields[3]), (-90...90).contains(lat),
                  let lon = Double(fields[4]), (-180...180).contains(lon) else {
                throw Problem("纬度应在 ±90° 内，经度应在 ±180° 内。", line: row)
            }
            switch fields[0].lowercased() {
            case "station":
                guard fields[2].isEmpty, let height = Double(fields[5].isEmpty ? "0" : fields[5]),
                      (-0.5...10).contains(height) else {
                    throw Problem("地面站时间请留空，高度可留空或填写 −0.5 至 10 千米。", line: row)
                }
                guard stations.count < 64, !stations.contains(where: { $0.name == name }) else {
                    throw Problem("地面站重名或超过 64 个。", line: row)
                }
                stations.append(.init(name: name, point: .init(latitude: lat, longitude: lon, altitude: height)))
            case "satellite":
                guard samples[name] != nil || samples.count < 64 else { throw Problem("一次最多导入 64 颗卫星。") }
                guard let altitude = Double(fields[5]), (80...50_000).contains(altitude) else {
                    throw Problem("卫星高度应在 80 至 50,000 千米之间。", line: row)
                }
                guard let date = utcParser.date(fields[2]) else {
                    throw Problem("请用 UTC 时间，例如 2026-01-01T00:00:00Z。", line: row)
                }
                guard timestamps[name, default: []].insert(date).inserted else {
                    throw Problem("同一颗卫星在该时刻已有采样点。", line: row)
                }
                samples[name, default: []].append(.init(date: date, point: .init(latitude: lat, longitude: lon, altitude: altitude)))
            default:
                throw Problem("首列请用 satellite 或 station。", line: row)
            }
        }
        guard !samples.isEmpty || !stations.isEmpty else { throw Problem("文件没有站点或卫星采样点。") }
        let tracks: [DutyGlobe.Track] = try samples.keys.sorted().map { name in
            guard let points = samples[name], points.count >= 2 else { throw Problem("每颗卫星至少需要两个不同时间的采样点。") }
            return .init(name: name, samples: points.sorted { $0.date < $1.date })
        }
        return .init(tracks: tracks, stations: stations)
    }
}
