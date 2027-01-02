import Foundation

/// One set of satellite/site pairs, independent of the direction from which it was opened.
/// Angles use the station's WGS84 local ENU frame, time is absolute and distances are in km.
enum DutyPassAnalysis {
    typealias Track = DutyGlobe.Track
    typealias Site = DutyGlobe.Station
    typealias Window = DutyGlobeAccess.Window
    typealias Issue = DutySTK.Issue

    struct Geometry: Sendable {
        let entryAzimuth, exitAzimuth: Double?
        let closest: Date
        let minimumKM: Double
        let direction: String?
    }

    struct Summary: Sendable {
        let covered, simultaneous: TimeInterval
        let maximumCount: Int
        let overlaps: Set<Window.ID>
        /// These are gaps in the computed set, not evidence that a station is idle.
        let gaps, intersections: [Range<Date>]
    }

    struct Output: Sendable {
        let report: DutyGlobeAccess.Report
        let tracks: [Track]
        let sites: [Site]
        let source: String
        let interval: ClosedRange<Date>
        let minimum: Double
        let geometry: [Window.ID: Geometry]
        let summary: Summary

        var isExample: Bool {
            tracks.contains { $0.simulation != nil } || ["演示","模拟","示例"].contains { source.contains($0) }
        }
    }

    static func solve(tracks: [Track], sites: [Site], interval: ClosedRange<Date>,
                      minimum: Double, source: String) throws -> Output {
        guard !tracks.isEmpty, !sites.isEmpty else { throw Issue("请至少选择一颗卫星和一个地面位置。") }
        guard tracks.count <= 2048 / sites.count else { throw Issue("查询组合超过 2048 组，请分批查询。") }
        guard Set(tracks.map(\.name)).count == tracks.count,
              Set(sites.map(\.name)).count == sites.count else { throw Issue("存在名称重复的卫星或站点，请核对来源。") }
        let report = try DutyGlobeAccess.solve(tracks: tracks, stations: sites, interval: interval, minimum: minimum)
        let lookup = Dictionary(uniqueKeysWithValues: tracks.map { ($0.name, $0) })
        var geometry = [Window.ID: Geometry]()
        for w in report.windows {
            try Task.checkCancellation()
            guard let track = lookup[w.track] else { continue }
            geometry[w.id] = try measure(w, track: track)
        }
        return Output(report: report, tracks: tracks, sites: sites, source: source,
                      interval: interval, minimum: minimum, geometry: geometry,
                      summary: summarize(report.windows, in: interval))
    }

    /// Half-open windows. A hand-over at exactly the same instant is not an overlap.
    static func summarize(_ windows: [Window], in interval: ClosedRange<Date>? = nil) -> Summary {
        var events: [(Date, Int, Window.ID)] = []
        events.reserveCapacity(windows.count * 2)
        for w in windows where w.start < w.end {
            events.append((w.start, 1, w.id))
            events.append((w.end, -1, w.id))
        }
        events.sort { a, b in
            if a.0 == b.0 { return a.1 < b.1 }
            return a.0 < b.0
        }
        var last = interval?.lowerBound
        var covered = 0.0, simultaneous = 0.0, maximumCount = 0
        var active = Set<Window.ID>(), overlaps = Set<Window.ID>()
        var gaps = [Range<Date>](), intersections = [Range<Date>]()
        for (time, delta, id) in events {
            if let last, last < time {
                let dt = time.timeIntervalSince(last)
                if active.isEmpty { gaps.append(last..<time) } else { covered += dt }
                if active.count > 1 {
                    simultaneous += dt
                    if let previous = intersections.last, previous.upperBound == last {
                        intersections[intersections.count - 1] = previous.lowerBound..<time
                    } else {
                        intersections.append(last..<time)
                    }
                }
            }
            if delta > 0 {
                if let one = active.first {
                    overlaps.insert(one)
                    overlaps.insert(id)
                }
                active.insert(id)
                maximumCount = max(maximumCount, active.count)
            } else { active.remove(id) }
            last = time
        }
        if let last, let stop = interval?.upperBound, last < stop { gaps.append(last..<stop) }
        return Summary(covered: covered, simultaneous: simultaneous, maximumCount: maximumCount,
                       overlaps: overlaps, gaps: gaps, intersections: intersections)
    }

    /// Find minimum slant range independently from maximum elevation. Search every sampled
    /// interval, including endpoints and interpolation knots. Never bridge an ephemeris gap.
    static func measure(_ w: Window, track: Track) throws -> Geometry? {
        guard track.name == w.track, w.start < w.end, w.peak >= w.start, w.peak <= w.end,
              w.end.timeIntervalSince(w.start) <= 604800,
              let first = track.position(at: w.start), let last = track.position(at: w.end) else { return nil }
        let observer = DutyGlobeAccess.Observer(w.station.point)
        func azimuth(_ point: DutyGlobe.Point) -> Double? {
            let p = point.ecef
            let look = observer.look(at: p)
            guard look.rangeKM > 0, abs(look.elevation) < 89.99999999,
                  abs(w.station.point.latitude) < 90 else { return nil }
            return observer.azimuth(p)
        }
        var best = w.peak, distance = Double.infinity
        func range(_ date: Date) -> Double? {
            guard let p = track.position(at: date) else { return nil }
            let ray = p.ecef - observer.origin
            let km = sqrt((ray * ray).sum())
            guard km.isFinite else { return nil }
            if km < distance { best = date; distance = km }
            return km
        }
        var start = w.start
        var index = track.index(at: start)
        guard range(w.peak) != nil, var left = range(start) else { return nil }
        while start < w.end {
            try Task.checkCancellation()
            while index < track.samples.count, track.samples[index].date <= start { index += 1 }
            var end = min(w.end, start.addingTimeInterval(30))
            if index < track.samples.count {
                end = min(end, track.samples[index].date)
                if index > 0 {
                    let a = track.samples[index - 1], b = track.samples[index]
                    guard a.canInterpolate(to: b) else { return nil }
                    if track.isOEM {
                        end = min(end, start.addingTimeInterval(b.date.timeIntervalSince(a.date) / 4))
                    }
                }
            }
            guard end > start, let right = range(end) else { return nil }
            let dt = end.timeIntervalSince(start)
            let h = min(dt/3, 0.001)
            guard let innerL = range(start.addingTimeInterval(h)),
                  let innerR = range(end.addingTimeInterval(-h)) else { return nil }
            // Refine interior minima, including extrema within one derivative step of a boundary.
            if (innerL < left && innerR < right) || (min(left, right) <= distance && left != right) {
                var a = start, b = end
                let ratio = (sqrt(5.0) - 1) / 2
                var l = b.addingTimeInterval(-dt * ratio), r = a.addingTimeInterval(dt * ratio)
                guard var x = range(l), var y = range(r) else { return nil }
                for _ in 0..<40 {
                    guard l < r, b.timeIntervalSince(a) > 0.00001 else { break }
                    if x <= y {
                        b = r; r = l; y = x
                        l = b.addingTimeInterval(-b.timeIntervalSince(a) * ratio)
                        guard let d = range(l) else { return nil }
                        x = d
                    } else {
                        a = l; l = r; x = y
                        r = a.addingTimeInterval(b.timeIntervalSince(a) * ratio)
                        guard let d = range(r) else { return nil }
                        y = d
                    }
                }
            }
            start = end
            left = right
        }
        var direction: String?
        let before = max(w.start, w.peak.addingTimeInterval(-0.25))
        let after = min(w.end, w.peak.addingTimeInterval(0.25))
        if let a = track.position(at: before), let b = track.position(at: after),
           abs(b.latitude - a.latitude) > 1e-9 {
            direction = b.latitude > a.latitude ? "升轨" : "降轨"
        }
        return Geometry(entryAzimuth: azimuth(first), exitAzimuth: azimuth(last),
                        closest: best, minimumKM: distance, direction: direction)
    }
}
