import Foundation

/// Public GP/TLE snapshots and local elements. Selections and files stay on device.
/// Satellite names are labels. The primary identity is the NORAD catalog number.
enum DutySatelliteCatalog {
    enum Origin: String, Sendable {
        case celesTrak = "CelesTrak", satNOGS = "SatNOGS", local = "本机根数"
        var title: String { rawValue + " · SGP4" }

        // Both URLs are fixed. No station, search text or satellite ID is sent.
        var url: URL? {
            switch self {
            case .celesTrak: return URL(string: "https://celestrak.org/NORAD/elements/gp.php?NAME=JILIN&FORMAT=CSV")
            case .satNOGS: return URL(string: "https://db.satnogs.org/api/tle/?format=json")
            case .local: return nil
            }
        }

        var responseLimit: Int { self == .satNOGS ? 2 * 1024 * 1024 : maximumBytes }
    }

    // CelesTrak requires suspending requests on a non-200 response, in
    // particular for at least 15 minutes after a server error.
    static func backoff(status: Int, retryAfter: TimeInterval?) -> TimeInterval {
        let pause: TimeInterval = (500...599).contains(status) ? 15 * 60 : refreshInterval
        guard let retryAfter, retryAfter.isFinite else { return pause }
        return max(pause, retryAfter)
    }

    static let maximumBytes = 512 * 1024
    static let refreshInterval: TimeInterval = 2 * 3600
    static let day: TimeInterval = 86400

    struct Entry: Identifiable, Sendable {
        let name: String
        let original: String
        let format: String
        let model: DutySGP4
        var convertedTLE: String?
        var internationalID: String?
        var id: String { model.catalogID }
        var epoch: Date { model.epoch }
        var provisional: Bool { name.uppercased().contains("OBJECT ") }
        var display: String {
            let upper = name.uppercased()
            guard upper.hasPrefix("JILIN") else { return name }
            return upper.replacingOccurrences(of: "^JILIN[- ]0?1(?=[ -]|$)", with: "吉林一号", options: .regularExpression)
                .replacingOccurrences(of: "JILIN ", with: "吉林 ")
                .replacingOccurrences(of: "GAOFEN", with: "高分")
                .replacingOccurrences(of: "KUANFU", with: "宽幅")
                .replacingOccurrences(of: "OBJECT", with: "临时编号")
        }

        func matches(_ query: String) -> Bool {
            let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty || id.contains(key) { return true }
            func compact(_ value: String) -> String {
                value.uppercased().filter { !$0.isWhitespace && $0 != "-" }
            }
            return compact(name).contains(compact(key)) || compact(display).contains(compact(key))
        }

        func eligible(_ start: Date) -> Bool {
            let offset = start.timeIntervalSince(epoch)
            return offset >= -day * 7 && offset + day <= day * 7
        }
    }

    struct Snapshot: Sendable {
        let items: [Entry]
        let rejected: Int
        let received: Date

        func usable(at date: Date) -> [Entry] {
            items.filter { !$0.provisional && $0.eligible(date) }
        }

        /// Do not let an error page, expired catalog, or truncated response
        /// replace the last usable snapshot, even if it was just downloaded.
        func validateUpdate(from previous: Snapshot?) throws {
            guard !usable(at: received).isEmpty else { throw Issue.noCurrent }
            guard let previous else { return }
            let epochs = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.epoch) })
            for old in previous.usable(at: received) {
                if let next = epochs[old.id] {
                    guard next >= old.epoch else { throw Issue.incomplete }
                } else if rejected > 0 {
                    throw Issue.incomplete
                }
            }
        }

        func fresh(at now: Date) -> Bool {
            (0..<refreshInterval).contains(now.timeIntervalSince(received))
        }
    }

    enum Issue: String, LocalizedError {
        case invalid = "未读到有效的近地轨道根数，请检查 TLE 行号、校验位或 GP CSV 表头。"
        case noCurrent = "目录没有覆盖当前 24 小时的已命名卫星，请换源或导入较新的根数。"
        case incomplete = "返回的根数比上次旧或不完整，未替换缓存。"
        case offline = "暂时无法连接目录，请检查网络、换源或导入文件。"
        case oversize = "根数文件过大，请使用 512 KB 以内的文本。"
        case limited = "目录服务暂时限制请求，请稍后重试。"
        case selection = "请勾选 1 至 256 颗可计算的卫星。"
        case stale = "预报超出所选根数历元前后 7 天，请调整起点或更新根数。"
        case unavailable = "部分根数无法生成有效轨迹，原数据未替换。请更换根数或减少所选卫星。"
        var errorDescription: String? { rawValue }
    }

    static func publicName(_ name: String) -> Bool {
        let pattern = #"^JILIN(?:[- ]0?1(?=[ -]|$)| GAOFEN OBJECT [A-Z0-9]+$)"#
        return name.uppercased().range(of: pattern, options: .regularExpression) != nil
    }

    static func parse(_ bytes: Data, publicOnly: Bool, received: Date) throws -> Snapshot {
        guard bytes.count <= maximumBytes else { throw Issue.oversize }
        guard let raw = String(data: bytes, encoding: .utf8) else { throw Issue.invalid }
        let input = raw.drop(while: { $0 == "\u{feff}" }).split(whereSeparator: \.isNewline)
        if let header = input.first, header.contains("NORAD_CAT_ID"), header.contains(",") {
            return try parseGP(input, publicOnly: publicOnly, received: received)
        }
        var byID = [String: Entry]()
        var rejected = 0
        var label: String?
        var i = 0
        while i < input.count {
            try Task.checkCancellation()
            let line = String(input[i])
            i += 1
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if !line.hasPrefix("1 ") {
                if line.hasPrefix("2 ") || line.utf8.count > 128 {
                    label = nil
                    rejected += 1
                } else {
                    if label != nil { rejected += 1 }
                    label = String(line.dropFirst(line.hasPrefix("0 ") ? 2 : 0)).trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            defer { label = nil }
            guard i < input.count, input[i].hasPrefix("2 ") else { rejected += 1; continue }
            let second = String(input[i])
            i += 1
            guard let model = try? DutySGP4(line1: line, line2: second) else { rejected += 1; continue }
            let name = label ?? "NORAD " + model.catalogID
            guard !name.isEmpty, name.count <= 64, name.rangeOfCharacter(from: .controlCharacters) == nil else {
                rejected += 1; continue
            }
            if publicOnly && !publicName(name) { rejected += 1; continue }
            let entry = Entry(name: name, original: line + "\n" + second, format: "TLE", model: model,
                              internationalID: tleInternationalID(line))
            if let previous = byID[entry.id], previous.epoch >= entry.epoch { continue }
            byID[entry.id] = entry
        }
        if label != nil { rejected += 1 }
        return try snapshot(byID, rejected: rejected, received: received)
    }

    static func snapshot(_ byID: [String: Entry], rejected: Int, received: Date) throws -> Snapshot {
        guard !byID.isEmpty else { throw Issue.invalid }
        let items = byID.values.sorted { a,b in
            if a.provisional != b.provisional { return !a.provisional }
            return a.id < b.id
        }
        return Snapshot(items: items, rejected: rejected, received: received)
    }

    static func forecast(_ entries: [Entry], from start: Date, orientation: DutyPrecision.Table? = nil) throws -> DutyGlobe.Dataset {
        guard (1...256).contains(entries.count), Set(entries.map(\.id)).count == entries.count else { throw Issue.selection }
        guard entries.allSatisfy({ $0.eligible(start) }) else { throw Issue.stale }
        try orientation?.verify(from: start, to: start.addingTimeInterval(day))
        var tracks = [DutyGlobe.Track]()
        for entry in entries {
            let state: @Sendable (Date) -> DutyGlobeOEM.State? = { date in
                guard let v = try? entry.model.position(at: date) else { return nil }
                let teme = DutyGlobeOEM.State(segment: 0, position: v.position, velocity: v.velocity)
                return DutyPrecision.Frame.teme.fixed(teme, at: date, table: orientation)
            }
            var samples = [DutyGlobe.Sample]()
            samples.reserveCapacity(1441)
            for index in 0...1440 {
                if index % 32 == 0 { try Task.checkCancellation() }
                let date = start.addingTimeInterval(Double(index * 60))
                guard let earth = state(date) else { throw Issue.unavailable }
                let point = DutyGlobeOEM.State.geodetic(earth.position)
                guard (80...50_000).contains(point.altitude), point.latitude.isFinite, point.longitude.isFinite else {
                    throw Issue.unavailable
                }
                samples.append(.init(date: date, point: point, state: earth))
            }
            let name = entry.name == "NORAD " + entry.id ? entry.name : entry.name + " · " + entry.id
            let correction = orientation == nil ? "UT1≈UTC" : "EOP"
            let info = DutyPrecision.Info(label: "\(entry.format) · SGP4 · \(correction)", epoch: entry.epoch,
                                         frame: "TEME", earthOrientation: DutyPrecision.Frame.teme.description(orientation),
                                         method: "近地 SGP4 · WGS72 · 按查询时刻直接传播",
                                         notes: ["根数距历元越远误差通常越大。7 天是计算限制，不是精度保证。"])
            tracks.append(.init(name: name, samples: samples, precision: info, directState: state))
        }
        return .init(tracks: tracks, stations: [])
    }
}
