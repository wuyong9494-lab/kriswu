import Foundation

/// A per-report view over immutable geometry. Filtering never mutates opportunities,
/// the full engineering export, or the input used for STK comparison.
struct DutyImagingRank: Equatable, Sendable {
    typealias Candidate = DutyImaging.Candidate
    typealias Forecast = DutyCloudCover.Forecast
    typealias Weather = [Location:DutyCloudCover.Snapshot]

    struct Location: Hashable, Sendable {
        let latitude, longitude, height: Double
        init(_ p: DutyGlobe.Point) {
            latitude = p.latitude
            longitude = p.longitude
            height = p.altitude
        }
    }

    enum Order: String, CaseIterable, Sendable {
        case time = "候选时刻", opening = "最早开启", roll = "最小侧摆", light = "太阳高度"
        case resolution = "最细 GSD", cloud = "最少云量", weighted = "自定评分"
        case balance = "光照减离轴", area = "覆盖", span = "最长窗口", name = "卫星名称"
    }
    enum Side: String, CaseIterable, Sendable {
        case any = "全部", left = "左摆", zero = "无侧摆", right = "右摆"

        func accepts(_ degrees: Double) -> Bool {
            switch self {
            case .any: return true
            case .left: return degrees <= -0.0005
            case .zero: return abs(degrees) < 0.0005
            case .right: return degrees >= 0.0005
            }
        }
    }
    enum Criterion: String, CaseIterable, Sendable {
        case early = "更早开启", roll = "更小侧摆", light = "更高太阳", resolution = "更细 GSD", cloud = "更少云量"
    }

    // Name groups are a convenience, not a declaration of instrument capability.
    enum Series: String, CaseIterable, Sendable {
        case any = "全部系列", gaofen = "高分", kuanfu = "宽幅", video = "视频", spectrum = "光谱", other = "其他或待核"
        static func label(for name: String) -> Self {
            let text = name.uppercased()
            if text.contains("GAOFEN") || text.contains("高分") { return .gaofen }
            if text.contains("KUANFU") || text.contains("KUAN FU") || text.contains("宽幅") { return .kuanfu }
            if text.contains("SHIPIN") || text.contains("VIDEO") || text.contains("视频") { return .video }
            if text.contains("GUANGPU") || text.contains("SPECTR") || text.contains("光谱") { return .spectrum }
            return .other
        }
    }
    var order = Order.time
    var side = Side.any
    var series = Series.any
    var target: String?
    var maxCloud: Int?
    var minLight: Double?
    var excludeConflicts = false
    var weights: [Criterion:Int] = [.early:3, .roll:4, .light:3]

    var constrained: Bool {
        excludeConflicts || side != .any || series != .any || target != nil || maxCloud != nil || minLight != nil
    }

    struct Match: Identifiable, Sendable {
        let row: Candidate
        let forecast: Forecast?
        let score: Double?
        var id: DutyGlobeAccess.Window.ID { row.id }
    }

    /// Scores have fixed, disclosed anchors so changing a search term does not
    /// rescale the remaining rows. A missing requested input makes the score
    /// unavailable; it can never be treated as perfect weather or a zero GSD.
    func contributions(for row: Candidate, interval: ClosedRange<Date>, cloud: Int?) -> [Criterion:Double]? {
        let duration = interval.upperBound.timeIntervalSince(interval.lowerBound)
        guard duration > 0, !DutyOpportunity.conflicted(row) else { return nil }
        let selected = Criterion.allCases.filter { (weights[$0] ?? 0) > 0 }
        let total = selected.reduce(0.0) { $0 + Double(weights[$1] ?? 0) }
        guard total > 0 else { return nil }
        var values = [Criterion:Double]()
        for criterion in selected {
            let value: Double
            switch criterion {
            case .early: value = interval.upperBound.timeIntervalSince(row.window.start)/duration
            case .roll: value = 1 - abs(row.best.roll)/90
            case .light: value = (row.best.sunElevation + 90)/180
            case .resolution:
                guard let metres = row.groundSampleM, metres > 0, metres.isFinite else { return nil }
                value = 1/(1 + metres)
            case .cloud:
                guard let cloud, (0...100).contains(cloud) else { return nil }
                value = 1 - Double(cloud)/100
            }
            guard value.isFinite else { return nil }
            values[criterion] = min(1,max(0,value)) * 100 * Double(weights[criterion] ?? 0) / total
        }
        return values
    }

    func matches(_ report: DutyImaging.Report, query: String, weather: Weather, now: Date) -> [Match] {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let allowed = series == .any ? nil : Set(report.trackNames.filter { Series.label(for:$0) == series })
        let selected = report.candidates.compactMap { row -> Match? in
            guard !Task.isCancelled, !excludeConflicts || !DutyOpportunity.conflicted(row),
                  allowed?.contains(row.track) != false, target == nil || target == row.target.name,
                  side.accepts(row.best.roll), row.best.sunElevation >= (minLight ?? -90),
                  term.isEmpty || row.track.localizedStandardContains(term) || row.target.name.localizedStandardContains(term)
            else { return nil }
            let point = Location(row.target.point)
            var forecast: Forecast?
            if let entry = weather[point]?.forecast(at:row.instant,now:now),
               abs(entry.time.timeIntervalSince(row.instant)) <= 1800, let total = entry.total, (0...100).contains(total) {
                forecast = entry
            }
            if let maxCloud {
                guard let cloud = forecast?.total, cloud <= maxCloud else { return nil }
            }
            var score: Double?
            if order == .weighted, let values = contributions(for:row,interval:report.interval,cloud:forecast?.total) {
                score = Criterion.allCases.reduce(0.0) { $0 + (values[$1] ?? 0) }
            }
            return .init(row:row,forecast:forecast,score:score)
        }
        if Task.isCancelled { return [] }
        if order == .time { return selected } // DutyImaging.solve sorts by instant.
        return selected.sorted { a,b in
            let lhs = a.row, rhs = b.row
            switch order {
            case .time: break
            case .name:
                let comparison = lhs.track.localizedStandardCompare(rhs.track)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            case .opening:
                if lhs.window.start != rhs.window.start { return lhs.window.start < rhs.window.start }
            case .roll:
                if abs(lhs.best.roll) != abs(rhs.best.roll) { return abs(lhs.best.roll) < abs(rhs.best.roll) }
            case .light:
                if lhs.best.sunElevation != rhs.best.sunElevation { return lhs.best.sunElevation > rhs.best.sunElevation }
            case .span:
                if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
            case .area:
                let l = lhs.swath?.coveragePercent ?? -1, r = rhs.swath?.coveragePercent ?? -1
                if l != r { return l > r }
            case .balance:
                let l = lhs.best.sunElevation - lhs.best.offNadir, r = rhs.best.sunElevation - rhs.best.offNadir
                if l != r { return l > r }
            case .resolution:
                let l = lhs.groundSampleM ?? .infinity, r = rhs.groundSampleM ?? .infinity
                if l != r { return l < r }
            case .cloud:
                let l = a.forecast?.total ?? 101, r = b.forecast?.total ?? 101
                if l != r { return l < r }
            case .weighted:
                let l = a.score ?? -1, r = b.score ?? -1
                if l != r { return l > r }
            }
            return (lhs.instant,lhs.track,lhs.target.name) < (rhs.instant,rhs.track,rhs.target.name)
        }
    }
}

/// Custom UTC and local date pickers share a single absolute interval. Preserve
/// the original fractional second when a microsecond-formatted label is unchanged.
enum DutyImagingDates {
    static func resolve(_ start: String, _ end: String, original: ClosedRange<Date>?) -> ClosedRange<Date>? {
        var parser = DutySTK.Time()
        func read(_ raw: String, _ reference: Date?) -> Date? {
            let trimmed = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if let reference, trimmed == DutySTK.stamp(reference) { return reference }
            return parser.parse(trimmed)
        }
        guard let a = read(start,original?.lowerBound), let b = read(end,original?.upperBound),
              a < b, b.timeIntervalSince(a) <= 604_800 else { return nil }
        return a...b
    }
    static func bounds(_ tracks: [DutyGlobe.Track], selected: Set<String>) -> ClosedRange<Date>? {
        let input = tracks.filter { selected.contains($0.id) }
        guard let first = input.compactMap({ $0.samples.first?.date }).min(),
              let last = input.compactMap({ $0.samples.last?.date }).max(), first < last else { return nil }
        return first...last
    }
}
