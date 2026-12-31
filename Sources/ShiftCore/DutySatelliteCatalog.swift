import Foundation

/// Public CelesTrak 3LE snapshots and user-supplied two-line element sets.
/// Satellite names are labels. The primary identity is the NORAD catalog number.
enum DutySatelliteCatalog {
    static let publicURL = "https://celestrak.org/NORAD/elements/gp.php?NAME=JILIN&FORMAT=TLE"
    static let maximumBytes = 512 * 1024
    static let refreshInterval: TimeInterval = 2 * 3600
    static let day: TimeInterval = 86400

    struct Entry: Identifiable, Sendable {
        let name: String
        let line1: String
        let line2: String
        let model: DutySGP4
        var id: String { model.catalogID }
        var epoch: Date { model.epoch }
        var provisional: Bool { name.uppercased().contains("OBJECT ") }
        var display: String {
            let upper = name.uppercased()
            guard upper.hasPrefix("JILIN") else { return name }
            return upper.replacingOccurrences(of: "^JILIN[- ]0?1(?= |$)", with: "吉林一号", options: .regularExpression)
                .replacingOccurrences(of: "JILIN ", with: "吉林 ")
                .replacingOccurrences(of: "GAOFEN", with: "高分")
                .replacingOccurrences(of: "KUANFU", with: "宽幅")
        }

        func matches(_ query: String) -> Bool {
            let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return key.isEmpty || name.localizedCaseInsensitiveContains(key) || display.localizedCaseInsensitiveContains(key) || id.contains(key)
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

        func fresh(at now: Date) -> Bool {
            (0..<refreshInterval).contains(now.timeIntervalSince(received))
        }
    }

    enum Issue: String, LocalizedError {
        case invalid = "未读到有效的近地两行根数，请检查来源、行号和校验位。"
        case offline = "暂时无法连接 CelesTrak，请稍后重试或从文件导入 TLE。"
        case oversize = "根数文件过大，请使用 512 KB 以内的文本。"
        case limited = "目录服务暂时限制请求，请稍后重试。"
        case selection = "请勾选 1 至 256 颗可计算的卫星。"
        case stale = "预报超出所选根数历元前后 7 天，请调整起点或更新根数。"
        case unavailable = "部分根数无法生成有效轨迹，原数据未替换。请更换根数或减少所选卫星。"
        var errorDescription: String? { rawValue }
    }

    static func parse(_ bytes: Data, publicOnly: Bool, received: Date) throws -> Snapshot {
        guard bytes.count <= maximumBytes else { throw Issue.oversize }
        guard let raw = String(data: bytes, encoding: .utf8) else { throw Issue.invalid }
        let input = raw.drop(while: { $0 == "\u{feff}" }).split(whereSeparator: \.isNewline)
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
            if publicOnly {
                let pattern = #"^JILIN(?:[- ]0?1(?= |$)| GAOFEN OBJECT [A-Z0-9]+$)"#
                guard name.uppercased().range(of: pattern, options: .regularExpression) != nil else {
                    rejected += 1; continue
                }
            }
            let entry = Entry(name: name, line1: line, line2: second, model: model)
            if let previous = byID[entry.id], previous.epoch >= entry.epoch { continue }
            byID[entry.id] = entry
        }
        if label != nil { rejected += 1 }
        guard !byID.isEmpty else { throw Issue.invalid }
        let items = byID.values.sorted { a,b in
            if a.provisional != b.provisional { return !a.provisional }
            return a.id < b.id
        }
        return Snapshot(items: items, rejected: rejected, received: received)
    }

    static func forecast(_ entries: [Entry], from start: Date) throws -> DutyGlobe.Dataset {
        guard (1...256).contains(entries.count), Set(entries.map(\.id)).count == entries.count else { throw Issue.selection }
        guard entries.allSatisfy({ $0.eligible(start) }) else { throw Issue.stale }
        var tracks = [DutyGlobe.Track]()
        for entry in entries {
            var samples = [DutyGlobe.Sample]()
            samples.reserveCapacity(1441)
            for index in 0...1440 {
                if index % 32 == 0 { try Task.checkCancellation() }
                let date = start.addingTimeInterval(Double(index * 60))
                let vector = try entry.model.position(at: date)
                let earth = DutyClassicalOrbit.earthFixed(position: vector.position, velocity: vector.velocity, at: date)
                let point = DutyGlobeOEM.State.geodetic(earth.position)
                guard (80...50_000).contains(point.altitude), point.latitude.isFinite, point.longitude.isFinite else {
                    throw Issue.unavailable
                }
                samples.append(.init(date: date, point: point, state: earth))
            }
            let name = entry.name == "NORAD " + entry.id ? entry.name : entry.name + " · " + entry.id
            tracks.append(.init(name: name, samples: samples))
        }
        return .init(tracks: tracks, stations: [])
    }
}
