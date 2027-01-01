import Foundation

/// A local, read-only comparison of the active plan with continuous ephemeris coverage.
/// Nothing here imports a plan, records a transmission, or changes operational status.
enum DutyOrbitAudit {
    typealias Track = DutyGlobe.Track
    typealias Station = DutyGlobe.Station
    typealias Window = DutyGlobeAccess.Window
    typealias Horizon = DutyGlobeAccess.Horizon

    struct Satellite: Hashable, Sendable {
        let name, number: String

        init(_ row: PassPlanRow) {
            name = row.satellite.trimmingCharacters(in: .whitespacesAndNewlines)
            number = row.satelliteID.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// These bindings live only for the current batch and the current set of tracks and pins.
    struct Settings: Sendable, Equatable {
        var satellites: [Satellite: String] = [:]
        var stations: [String: String] = [:]
        var horizons: [String: Horizon] = [:]
    }

    enum Coverage: String, CaseIterable, Sendable {
        case complete = "完整覆盖"
        case partial = "部分重合"
        case outside = "无重合"
        case unknown = "资料不足"
    }

    struct Row: Identifiable, Sendable {
        let pass: DutyPlanner.Pass
        let track: Track?
        let station: Station?
        var problem: String?
        var windows: [Window] = []
        var uncovered: [ClosedRange<Date>] = []
        var id: Int { pass.id }
        var coverage: Coverage {
            guard problem == nil, let end = pass.end else { return .unknown }
            guard !uncovered.isEmpty else { return .complete }
            return uncovered.count == 1 && uncovered.first == pass.start...end ? .outside : .partial
        }
        var missingSeconds: TimeInterval? {
            guard coverage != .unknown else { return nil }
            return uncovered.reduce(0.0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) }
        }
    }

    /// The globe prefers the imported station on name conflicts. Audit must instead
    /// require a coordinate choice if a local pin of the same name disagrees.
    static func disambiguate(_ data: DutyGlobe.Dataset, pins: [Station]) -> DutyGlobe.Dataset {
        guard !pins.isEmpty else { return data }
        var stations = data.stations
        for pin in pins {
            guard !stations.contains(where: {
                $0.name == pin.name && $0.point.latitude == pin.point.latitude &&
                $0.point.longitude == pin.point.longitude && $0.point.altitude == pin.point.altitude
            }) else { continue }
            stations.append(pin)
        }
        let groups = Dictionary(grouping: stations, by: \.name)
        var reserved = Set(groups.keys), index: [String: Int] = [:]
        let resolved: [Station] = stations.map { station in
            guard (groups[station.name]?.count ?? 0) > 1 else { return station }
            var name: String
            repeat {
                index[station.name, default: 0] += 1
                name = station.name + " · 候选 " + String(index[station.name, default: 0])
            } while !reserved.insert(name).inserted
            return Station(name: name, point: station.point)
        }
        return .init(tracks: data.tracks, stations: resolved)
    }

    struct Resolver: Sendable {
        private var tracks: [String: [Track]] = [:]
        private var ambiguous = Set<String>()
        private let exact: [String: [Track]]
        private let stations: [String: [Station]]

        init(passes: DutyPlanner.Passes, data: DutyGlobe.Dataset) {
            exact = Dictionary(grouping: data.tracks, by: \.name)
            stations = Dictionary(grouping: data.stations, by: \.name)
            // "Same name" is not an identity when several plan IDs use it.
            var ids: [String: Set<String>] = [:]
            for pass in passes.events {
                let key = Satellite(pass.row)
                if !key.name.isEmpty, !key.number.isEmpty { ids[key.name, default: []].insert(key.number) }
            }
            ambiguous = Set(ids.keys.filter { (ids[$0]?.count ?? 0) > 1 })
            for track in data.tracks where track.simulation == nil {
                tracks[track.name, default: []].append(track)
            }
        }

        func track(_ row: PassPlanRow, settings: Settings = Settings()) -> Track? {
            let key = Satellite(row)
            guard !key.name.isEmpty || !key.number.isEmpty else { return nil }
            if let bound = settings.satellites[key] {
                guard let matches = exact[bound], matches.count == 1, matches[0].simulation == nil else { return nil }
                return matches[0]
            }
            let byNumber = key.number.isEmpty ? [] : tracks[key.number] ?? []
            let byName = key.name.isEmpty || ambiguous.contains(key.name) ? [] : tracks[key.name] ?? []
            if !byNumber.isEmpty, !byName.isEmpty, key.number != key.name { return nil }
            let matches = byNumber.isEmpty ? byName : byNumber
            return matches.count == 1 ? matches[0] : nil
        }

        func station(_ row: PassPlanRow, settings: Settings) -> Station? {
            guard !row.station.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let matches = stations[settings.stations[row.station] ?? row.station], matches.count == 1 else { return nil }
            return matches[0]
        }
    }

    static func compare(passes: DutyPlanner.Passes, data: DutyGlobe.Dataset, minimum: Double,
                        settings: Settings = Settings()) throws -> [Row] {
        try Task.checkCancellation()
        let resolver = Resolver(passes: passes, data: data)
        let items = DutyExecution.items(passes, reports: [:], now: passes.batchDate ?? .distantPast)
        return try items.map { item in
            try Task.checkCancellation()
            let pass = item.pass
            let track = resolver.track(pass.row, settings: settings)
            let station = resolver.station(pass.row, settings: settings)
            var result = Row(pass: pass, track: track, station: station)
            func unknown(_ reason: String) -> Row { result.problem = reason; return result }
            guard let end = pass.end, end > pass.start else { return unknown("请核对计划结束时间") }
            guard !item.needsReview else { return unknown("计划重复、字段缺失或识别有疑问，请先核实原表") }
            guard let track else { return unknown("卫星未唯一匹配，请核对名称或编号") }
            guard let station else { return unknown("站点未唯一匹配，请核对名称和坐标") }
            let span = end.timeIntervalSince(pass.start)
            guard span <= 7 * 86_400 else { return unknown("单圈超出 7 天，请核对起止时间") }
            guard let interval = try continuousRange(track, from: pass.start, to: end) else {
                return unknown("星历未覆盖完整计划，或时段内存在采样断点")
            }
            do {
                let selected = settings.horizons[station.name].map { [station.name: $0] } ?? [:]
                let report = try DutyGlobeAccess.solve(tracks: [track], stations: [station],
                                                        interval: interval, minimum: minimum, horizons: selected)
                guard report.unavailable.isEmpty, report.partial.isEmpty else {
                    return unknown("星历覆盖不完整")
                }
                result.windows = report.windows
                // A mask may split a single geometric pass. Include every interior gap.
                var cursor = pass.start
                for window in result.windows where window.end > pass.start && window.start < end {
                    if window.start > cursor { result.uncovered.append(cursor...window.start) }
                    cursor = max(cursor, min(window.end, end))
                }
                if cursor < end { result.uncovered.append(cursor...end) }
                return result
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return unknown(error.localizedDescription)
            }
        }
    }

    /// Include up to ten minutes of context on each side, stopping before gaps.
    /// A gap outside the plan does not invalidate an otherwise verifiable interval.
    private static func continuousRange(_ track: Track, from start: Date, to end: Date) throws -> ClosedRange<Date>? {
        let samples = track.samples
        var first = track.index(at: start), last = track.index(at: end)
        guard first < samples.count, last < samples.count else { return nil }
        if samples[first].date > start { first -= 1 }
        guard first >= 0, first < last else { return nil }
        for i in first..<last {
            if i % 256 == 0 { try Task.checkCancellation() }
            guard samples[i].canInterpolate(to: samples[i + 1]) else { return nil }
        }
        let margin = min(600, (7 * 86_400 - end.timeIntervalSince(start)) * 0.5)
        let left = start.addingTimeInterval(-margin), right = end.addingTimeInterval(margin)
        while first > 0 && samples[first].date > left && samples[first - 1].canInterpolate(to: samples[first]) {
            first -= 1
        }
        while last + 1 < samples.count && samples[last].date < right && samples[last].canInterpolate(to: samples[last + 1]) {
            last += 1
        }
        return max(samples[first].date, left)...min(samples[last].date, right)
    }
}
