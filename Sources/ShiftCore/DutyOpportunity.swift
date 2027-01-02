import Foundation

/// Ranks existing, solved geometric candidates. Filters never move interval edges.
/// Indices always refer to the immutable rows received when the sheet opened.
struct DutyOpportunity: Sendable {
    typealias Candidate = DutyImaging.Candidate

    enum Goal: String, CaseIterable, Sendable {
        case nearest = "离轴最小"
        case sunlight = "太阳最高"
        case earliest = "中心最早"
        case contribution = "新增覆盖最多"
    }

    struct Query: Equatable, Sendable {
        /// nil denotes cross-target manual comparison, with no automatic preference.
        var target: String?
        var minimumSun = -90.0
        var hideConflicts = false
        var requireFreshElements = false
        var goal = Goal.nearest
        var manualA: Int?
        var manualB: Int?

        mutating func resetPicks() {
            manualA = nil
            manualB = nil
        }
    }

    struct Areas: Sendable {
        let unionPercent, overlapPercent, addedPercent, addedKM2: Double
        let estimated: Bool
    }

    struct Delta: Sendable {
        let seconds, duration, offNadir, rollMagnitude, sun, distance: Double
        let reverses, sameTarget: Bool
        init(_ a: Candidate, _ b: Candidate) {
            seconds = b.instant.timeIntervalSince(a.instant)
            duration = b.duration - a.duration
            offNadir = b.best.offNadir - a.best.offNadir
            rollMagnitude = abs(b.best.roll) - abs(a.best.roll)
            sun = b.best.sunElevation - a.best.sunElevation
            distance = b.best.range - a.best.range
            reverses = abs(a.best.roll) >= 0.0005 && abs(b.best.roll) >= 0.0005 && a.best.roll*b.best.roll < 0
            sameTarget = a.target.name == b.target.name && a.target.point.latitude == b.target.point.latitude
                && a.target.point.longitude == b.target.point.longitude && a.target.point.altitude == b.target.point.altitude
        }
    }

    let query: Query
    let total: Int
    let matches: [Int]
    let a, b: Int?
    let manualA, manualB: Bool
    let ageHoursA, ageHoursB: Double?
    let delta: Delta?
    let areas: Areas?
    /// Includes only pairs with two projectable swaths. A missing swath is never zero.
    let comparablePairs: Int
    let anchorIsBest: Bool

    static func initial(_ rows: [Candidate]) -> Query {
        let counts = rows.reduce(into:[String:Int]()) { $0[$1.target.name,default:0] += 1 }
        let shared = rows.first { (counts[$0.target.name] ?? 0) > 1 }
        return Query(target:shared?.target.name ?? (counts.count == 1 ? rows.first?.target.name : nil))
    }

    static func conflicted(_ row: Candidate) -> Bool {
        row.terrain?.visibility == .blocked || row.pointing?.inside == false
    }

    /// OEM's precision.epoch is its first sample, not a TLE/OMM element epoch.
    static func elementEpochs(_ tracks: [DutyGlobe.Track]) -> [String: Date] {
        var result: [String: Date] = [:]
        for track in tracks {
            guard track.simulation == nil, let info = track.precision, info.frame == "TEME",
                  info.method.contains("SGP4"), let epoch = info.epoch else { continue }
            result[track.id] = epoch
        }
        return result
    }

    /// The per-scene chronological contribution in the full report may contain
    /// third-party overlaps. Recompute exactly this pair in the same projection.
    static func pair(_ first: Candidate, _ second: Candidate, region: DutyImagingRegion?) throws -> Areas? {
        guard let region, first.id != second.id, first.target.name == region.center.name,
              Delta(first,second).sameTarget, first.swath != nil, second.swath != nil else { return nil }
        var rows = [first,second]
        guard let result = try DutyImagingCoverage.analyze(region:region,rows:&rows),
              result.scenes == 2, let a = rows[0].swath?.coveragePercent else { return nil }
        let increment = max(0,result.coveragePercent - a)
        return Areas(unionPercent:result.coveragePercent,overlapPercent:result.overlapPercent,
                     addedPercent:increment,addedKM2:result.areaKM2*increment/100,estimated:result.highDensity)
    }

    static func evaluate(_ rows: [Candidate], region: DutyImagingRegion?, query: Query,
                         epochs: [String: Date] = [:]) throws -> Self {
        try Task.checkCancellation()
        guard (-90...90).contains(query.minimumSun) else { throw DutyImaging.Issue("请核对太阳高度下限。") }
        func age(_ index: Int) -> Double? {
            let row = rows[index]
            guard let epoch = epochs[row.track] else { return nil }
            let value = abs(row.instant.timeIntervalSince(epoch))/3600
            return value.isFinite ? value : nil
        }
        let same = rows.indices.filter { query.target == nil || rows[$0].target.name == query.target }
        let valid = same.filter { i in
            rows[i].best.sunElevation >= query.minimumSun && (!query.hideConflicts || !conflicted(rows[i]))
                && (!query.requireFreshElements || (age(i) ?? .infinity) <= 48)
        }.sorted { l,r in
            let a = rows[l], b = rows[r]
            if a.instant != b.instant { return a.instant < b.instant }
            if a.track != b.track { return a.track < b.track }
            if a.target.name != b.target.name { return a.target.name < b.target.name }
            return a.window.start < b.window.start
        }
        let manualA = query.manualA.flatMap { valid.contains($0) ? $0 : nil }
        let first = manualA ?? valid.first
        let alternatives = valid.filter { $0 != first }
        let manualB = query.manualB.flatMap { alternatives.contains($0) ? $0 : nil }
        var second = manualB
        var areas: Areas?
        var pairs = 0
        var anchorIsBest = false
        if let first {
            let a = rows[first]
            if query.target == nil {
                second = manualB ?? alternatives.first
            } else if manualB == nil {
                switch query.goal {
                case .nearest, .sunlight, .earliest:
                    // Strict comparison retains the chronologically first tie.
                    func preferred(_ i:Int, over j:Int) -> Bool {
                        switch query.goal {
                        case .nearest: return rows[i].best.offNadir < rows[j].best.offNadir
                        case .sunlight: return rows[i].best.sunElevation > rows[j].best.sunElevation
                        case .earliest: return rows[i].instant < rows[j].instant
                        case .contribution: return false
                        }
                    }
                    second = alternatives.min { preferred($0,over:$1) }
                    if let second { anchorIsBest = !preferred(second,over:first) }
                case .contribution:
                    for i in alternatives {
                        try Task.checkCancellation()
                        guard let candidate = try pair(a,rows[i],region:region) else { continue }
                        pairs += 1
                        if candidate.addedPercent > (areas?.addedPercent ?? -1) {
                            second = i
                            areas = candidate
                        }
                    }
                }
            }
            if let second, areas == nil {
                areas = try pair(a,rows[second],region:region)
                if areas != nil { pairs = 1 }
            }
        }
        try Task.checkCancellation()
        let delta: Delta?
        if let first, let second { delta = Delta(rows[first],rows[second]) }
        else { delta = nil }
        return Self(query:query,total:same.count,matches:valid,a:first,b:second,
                    manualA:manualA != nil,manualB:manualB != nil,
                    ageHoursA:first.flatMap(age),ageHoursB:second.flatMap(age),delta:delta,areas:areas,
                    comparablePairs:pairs,anchorIsBest:anchorIsBest)
    }
}
