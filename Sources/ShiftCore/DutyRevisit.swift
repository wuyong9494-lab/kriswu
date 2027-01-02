import Foundation

/// All results belong to one analysis request. A missing footprint is not
/// converted into a zero-width footprint or treated as a nadir observation.
enum DutyRevisit {
    typealias Point = DutyGlobe.Point
    typealias Issue = DutyImaging.Issue
    typealias Window = DutyGlobeAccess.Window
    typealias Span = ClosedRange<Date>

    /// Vincenty direct on the WGS84 ellipsoid. Horizontal distances use the
    /// same reference as DutySurfaceSurvey. Keep the requested ellipsoid height.
    static func circle(center: Point, radiusKM: Double) throws -> DutyImagingRegion {
        guard DutyImagingRegion.valid(center), abs(center.latitude) < 85, (0.1...240).contains(radiusKM) else {
            throw Issue("请核对圆心坐标，半径限 0.1 至 240 km。")
        }
        let rad = DutyGlobe.radians, f = 1 / 298.257223563
        let a = Point.wgs84A, b = a * (1 - f)
        let u = atan((1 - f) * tan(center.latitude * rad)), cu = cos(u), su = sin(u)
        var ring = [Point]()
        for i in 0..<64 {
            let heading = 2 * Double.pi * Double(i) / 64
            let sinAlpha = cu * sin(heading), c2 = max(0, 1 - sinAlpha * sinAlpha)
            let k = c2 * (a*a - b*b) / (b*b)
            let scale = 1 + k/16384 * (4096 + k * (-768 + k * (320 - 175*k)))
            let t = k/1024 * (256 + k * (-128 + k * (74 - 47*k)))
            let first = atan2(su, cu * cos(heading)), base = radiusKM / (b * scale)
            var angle = base
            for _ in 0..<8 {
                let m = cos(2*first + angle), s = sin(angle), c = cos(angle)
                let last = t/6 * m * (4*s*s - 3) * (4*m*m - 3)
                let next = base + t*s * (m + t/4 * (c*(2*m*m - 1) - last))
                let delta = next - angle
                angle = next
                if abs(delta) < 1e-14 { break }
            }
            let m = cos(2*first + angle), s = sin(angle), c = cos(angle)
            let lat = atan2(su*c + cu*s*cos(heading), (1-f)*hypot(sinAlpha, su*s - cu*c*cos(heading)))
            let lambda = atan2(s*sin(heading), cu*c - su*s*cos(heading))
            let w = f/16*c2*(4 + f*(4 - 3*c2))
            let arc = lambda - (1-w)*f*sinAlpha*(angle + w*s*(m + w*c*(2*m*m - 1)))
            ring.append(Point(latitude: lat/rad, longitude: (center.longitude + arc/rad).remainder(dividingBy:360),
                              altitude: center.altitude))
        }
        return try DutyImagingRegion(ring,circleCenter:center)
    }

    /// A continuous opportunity shared by two satellites is one visit.
    /// Revisit period is start-to-start; wait is end-to-start, including
    /// the leading and trailing portions of the requested observation interval.
    struct Timeline: Sendable {
        let visits: [Span]
        let gaps: [Span]
        let meanPeriod, minPeriod: Double?
        var maxWait: Double { gaps.first.map { $0.upperBound.timeIntervalSince($0.lowerBound) } ?? 0 }
        init(_ input: [Span], interval: Span) {
            var merged = [Span]()
            for span in input.sorted(by: { $0.lowerBound < $1.lowerBound }) where span.overlaps(interval) {
                let clipped = span.clamped(to: interval)
                if let previous = merged.last, clipped.lowerBound <= previous.upperBound {
                    merged[merged.count-1] = previous.lowerBound...max(previous.upperBound, clipped.upperBound)
                } else {
                    merged.append(clipped)
                }
            }
            visits = merged
            var cursor = interval.lowerBound, holes = [Span](), periods = [Double]()
            for (i, visit) in merged.enumerated() {
                if visit.lowerBound > cursor { holes.append(cursor...visit.lowerBound) }
                if i > 0 { periods.append(visit.lowerBound.timeIntervalSince(merged[i-1].lowerBound)) }
                cursor = visit.upperBound
            }
            if cursor < interval.upperBound { holes.append(cursor...interval.upperBound) }
            gaps = holes.sorted {
                let a = $0.upperBound.timeIntervalSince($0.lowerBound)
                let b = $1.upperBound.timeIntervalSince($1.lowerBound)
                return a == b ? $0.lowerBound < $1.lowerBound : a > b
            }
            meanPeriod = periods.isEmpty ? nil : periods.reduce(0,+) / Double(periods.count)
            minPeriod = periods.min()
        }
    }

    struct Day: Identifiable, Sendable {
        let id: Date
        var passes = 0, candidates = 0
    }
    struct Site: Identifiable, Sendable {
        let id: String
        let days: [Day]
        let timeline: Timeline
        let count: Int
        let changes: [Change]
        var stars: Int { changes.filter { $0.candidates > 0 }.count }
        var available: Double { timeline.visits.reduce(0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) } }
    }
    struct Change: Identifiable, Sendable {
        let id: String
        let candidates: Int
        let lostSeconds: Double
        let waitWithout: Double
    }
    struct Cell: Identifiable, Sendable {
        let id: Int
        let location: Point
        let timeline: Timeline
        let tracks: Set<String>
    }
    struct Grid: Sendable {
        let cells: [Cell]
        let projected: Bool
        let valid: Int
        let unique: [String:Int]
        let counts: [String:Int]
        var covered: Int { cells.filter { !$0.tracks.isEmpty }.count }
        var peak: Int { cells.map { $0.timeline.visits.count }.max() ?? 0 }

        init(cells: [Cell], projected: Bool, valid: Int) {
            self.cells = cells
            self.projected = projected
            self.valid = valid
            var unique = [String:Int](), counts = [String:Int]()
            for cell in cells {
                for track in cell.tracks {
                    counts[track,default:0] += 1
                    if cell.tracks.count == 1 { unique[track,default:0] += 1 }
                }
            }
            self.unique = unique
            self.counts = counts
        }
    }
    struct Result: Sendable {
        let sites: [Site]
        let geometric, projected: Grid?
        let missing: [String]
        let partial: [String]
        let unverified: Int
        var incomplete: Bool { !missing.isEmpty || !partial.isEmpty || unverified > 0 }
    }

    private static func days(interval: Span, passes: [Window], windows: [Window]) -> [Day] {
        let midnight = floor(interval.lowerBound.timeIntervalSince1970 / 86400) * 86400
        var date = Date(timeIntervalSince1970:midnight)
        var rows = [Day]()
        while date < interval.upperBound {
            rows.append(Day(id:date))
            date = date.addingTimeInterval(86400)
        }
        // Assign a crossing of midnight only to the day on which it starts.
        func index(_ w: Window) -> Int {
            min(rows.count - 1, max(0, Int((w.start.timeIntervalSince1970 - midnight)/86400)))
        }
        for row in passes { let i = index(row); rows[i].passes += 1 }
        for row in windows { let i = index(row); rows[i].candidates += 1 }
        return rows
    }

    static func site(_ name: String, tracks: [String], passes: [Window], windows: [Window], interval: Span) throws -> Site {
        let seconds = interval.upperBound.timeIntervalSince(interval.lowerBound)
        guard seconds > 0, seconds <= 604800 else { throw Issue("请核对重访时段。") }
        let all = Timeline(windows.map { $0.start...$0.end }, interval:interval)
        func duration(_ t: Timeline) -> Double {
            t.visits.reduce(0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) }
        }
        let baseline = duration(all)
        var changes = [Change]()
        let count = Dictionary(grouping:windows, by:\.track).mapValues(\.count)
        for track in tracks {
            try Task.checkCancellation()
            let n = count[track,default:0]
            let other = n == 0 ? all : Timeline(windows.compactMap {
                $0.track == track ? nil : $0.start...$0.end
            }, interval:interval)
            changes.append(Change(id:track,candidates:n,lostSeconds:max(0,baseline-duration(other)),waitWithout:other.maxWait))
        }
        changes.sort { $0.lostSeconds == $1.lostSeconds ? $0.id < $1.id : $0.lostSeconds > $1.lostSeconds }
        return Site(id:name, days:days(interval:interval,passes:passes,windows:windows),
                    timeline:all,count:windows.count,changes:changes)
    }

    static func analyze(_ report: DutyImaging.Report, tracks: [DutyGlobe.Track]) throws -> Result {
        try Task.checkCancellation()
        let names = Set(report.trackNames)
        let selected = tracks.filter { names.contains($0.name) }
        let span = report.interval
        let seconds = span.upperBound.timeIntervalSince(span.lowerBound)
        guard !names.isEmpty, Set(selected.map(\.name)) == names, selected.count == names.count,
              !report.targets.isEmpty, seconds > 0, seconds <= 604800 else {
            throw Issue("本次星历与分析范围不匹配，请重新计算成像机会。")
        }
        let access = try DutyGlobeAccess.solve(tracks:selected, stations:report.targets, interval:span, minimum:0)
        let passes = Dictionary(grouping:access.windows, by:{ $0.station.name })
        let imaging = Dictionary(grouping:report.candidates.map(\.window), by:{ $0.station.name })
        let sites = try report.targets.map {
            try site($0.name, tracks:report.trackNames, passes:passes[$0.name] ?? [],
                     windows:imaging[$0.name] ?? [], interval:span)
        }
        var geometric: Grid?, projected: Grid?
        if let region = report.region {
            // Bounded extra work, independent of the number of projected scenes.
            // Use deterministic stratification of the local equal-area samples.
            let budget = 600 * 86400 / max(1, seconds * Double(selected.count))
            let n = min(region.samples.count, max(1,Int(budget)))
            var indices = [Int]()
            for i in 0..<n { indices.append((2*i + 1) * region.samples.count / (2*n)) }
            let points = indices.map { DutyGlobe.Station(name:String($0),point:region.samples[$0]) }
            // A dense polar orbit can overflow the per-query pass limit.
            // Split only the added grid analysis, keeping the original solution intact.
            var hits = [String:[Window]]()
            let block = max(1, n / 3)
            for index in stride(from:0,to:points.count,by:block) {
                try Task.checkCancellation()
                let group = Array(points[index..<min(points.count,index+block)])
                let visibility = try DutyGlobeAccess.solve(tracks:selected,stations:group,interval:span,minimum:0)
                for row in visibility.windows { hits[row.station.name,default:[]].append(row) }
            }
            let cells = indices.map { i -> Cell in
                let rows = hits[String(i)] ?? []
                return Cell(id:i,location:region.samples[i], timeline:Timeline(rows.map { $0.start...$0.end }, interval:span),
                            tracks:Set(rows.map(\.track)))
            }
            geometric = Grid(cells:cells,projected:false,valid:hits.values.reduce(0) { $0 + $1.count })
            if let model = report.combined {
                let plane = DutyImagingCoverage.Projection(reference:region.center.point)
                var mapped = [Cell]()
                for (i,p) in region.samples.enumerated() {
                    try Task.checkCancellation()
                    guard let scenes = model.hits(at:plane.project(p)) else { continue }
                    let rows = scenes.map { report.candidates[model.indices[$0]] }
                    // The centre of a strip is known, per-detector exposure times are not.
                    let instants = rows.map { $0.instant...$0.instant }
                    mapped.append(Cell(id:i,location:p,timeline:Timeline(instants,interval:span),tracks:Set(rows.map(\.track))))
                }
                if !mapped.isEmpty { projected = Grid(cells:mapped,projected:true,valid:model.scenes) }
            }
        }
        return Result(sites:sites, geometric:geometric, projected:projected,
                      missing:access.unavailable, partial:access.partial, unverified:report.indeterminate)
    }
}
