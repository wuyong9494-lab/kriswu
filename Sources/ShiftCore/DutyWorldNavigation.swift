import Foundation

/// Display and transport use the source epochs and the same discontinuities as the orbit solver.
enum DutyWorldNavigation {
    typealias Track = DutyGlobe.Track
    typealias Point = DutyGlobe.Point
    typealias V = SIMD3<Double>

    /// Ascending equator crossings, not official revolution identifiers. Never span an OEM break.
    static func crossings(track: Track, range: ClosedRange<Date>) throws -> [Date] {
        var answer = [Date]()
        let lo = range.lowerBound, hi = range.upperBound
        guard hi > lo, hi.timeIntervalSince(lo) <= 7 * 86400 + 0.001 else { return [] }
        func append(_ a: Date, _ b: Date) {
            guard b > a else { return }
            var left = a, right = b
            for _ in 0..<26 {
                let length = right.timeIntervalSince(left)
                if length <= 0.00025 { break }
                let mid = left.addingTimeInterval(length/2)
                guard let p = track.position(at: mid) else { return }
                if p.latitude < 0 { left = mid } else { right = mid }
            }
            if range.contains(right) { answer.append(right) }
        }
        if track.simulation != nil {
            var t = lo
            var lat = track.position(at: lo)?.latitude
            while t < hi {
                try Task.checkCancellation()
                let next = min(hi,t.addingTimeInterval(120))
                let latter = track.position(at: next)?.latitude
                if let x = lat, let y = latter, x < 0, y >= 0 { append(t,next) }
                lat = latter
                t = next
            }
        } else if track.samples.count > 1 {
            let first = max(1,track.index(at:lo))
            let last = min(track.samples.count-1,track.index(at:hi))
            if last < first { return [] }
            for i in first...last {
                if i.isMultiple(of: 128) { try Task.checkCancellation() }
                let a = track.samples[i-1], b = track.samples[i]
                guard a.point.latitude < 0, b.point.latitude >= 0, a.canInterpolate(to: b) else { continue }
                append(a.date,b.date)
            }
        }
        return answer
    }

    /// Solar eclipse estimate in ECEF using a parallel beam and WGS84 ellipsoid.
    /// Accounts for twilight delay at altitude. Does not assert measured power.
    static func inShadow(_ satellite: Point, sun: Point) -> Bool {
        let p = satellite.ecef
        let n = sun.normal
        let a = Point.wgs84A
        let b = a * sqrt(1-Point.wgs84E2)
        let scaled = V(p.x/a,p.y/a,p.z/b)
        let ray = V(n.z/a,n.x/a,n.y/b)
        let d = (scaled*ray).sum()
        guard d < 0 else { return false }
        let closest = scaled - ray * (d/(ray*ray).sum())
        return (closest*closest).sum() < 1
    }

    static func elapsed(_ current: Date, _ elapsed: Double, rate: Int, reverse: Bool,
                        range: ClosedRange<Date>) -> (Date,Bool) {
        let dt = max(0,elapsed) * Double(max(0,rate))
        let first = range.lowerBound, last = range.upperBound
        let date = max(first,min(last,current.addingTimeInterval(reverse ? -dt : dt)))
        return (date, reverse ? date > first : date < last)
    }

    static func prepare(_ current: Date, reverse: Bool, range: ClosedRange<Date>,
                        reset: Bool = false) -> Date {
        guard range.contains(current), !reset,
              reverse ? current > range.lowerBound : current < range.upperBound else {
            return reverse ? range.upperBound : range.lowerBound
        }
        return current
    }

    /// Distinguish orbit drift relative to Earth from motion in an inertial frame.
    static func groundSpeed(track: Track, at instant: Date) -> Double? {
        guard let head = track.position(at:instant) else { return nil }
        var a = head, b = head
        var interval = 0.0
        if let before = track.position(at:instant.addingTimeInterval(-0.5)) { a = before; interval += 0.5 }
        if let after = track.position(at:instant.addingTimeInterval(0.5)) { b = after; interval += 0.5 }
        guard interval > 0 else { return nil }
        return DutySurfaceSurvey.leg(a,b).distance / interval
    }

    /// Full-resolution states at each instant, bounded to the requested segment.
    static func videoSpan(track: Track, at instant: Date, range: ClosedRange<Date>?) -> ClosedRange<Date>? {
        guard track.simulation == nil, track.samples.count > 1,
              track.position(at:instant) != nil else { return nil }
        let index = track.index(at:instant)
        guard index < track.samples.count else { return nil }
        let from = range?.lowerBound ?? instant.addingTimeInterval(-300)
        let to = range?.upperBound ?? instant.addingTimeInterval(300)
        guard instant >= from, instant <= to else { return nil }
        var i = index, j = index
        while i > 0, track.samples[i].date > from, track.samples[i-1].canInterpolate(to:track.samples[i]) { i -= 1 }
        while j+1 < track.samples.count, track.samples[j].date < to, track.samples[j].canInterpolate(to:track.samples[j+1]) { j += 1 }
        let start = max(from,track.samples[i].date)
        let end = min(to,track.samples[j].date)
        if range != nil && (start != from || end != to) { return nil }
        return end > start ? start...end : nil
    }
}
